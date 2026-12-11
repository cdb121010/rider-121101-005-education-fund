#!/usr/bin/env python3
# 生成 edu_tb 可重放的 64 位事件 hex（与 fixture trace 同格式：delay/type/A/B）。
# 用法: python3 -I gen_cases.py <输出目录>
import os
import sys

# 事件类型（与 sim/sim_defs.vh 保持一致）
EV = dict(
    CERT=1, REL=2, APPROVE=3, RCPT=4, REVOKE=5, TERM=6, QUERY=7,
    VCH=8, WINDOW=9, CONFIG=10, POWER=11, GRANT=12, NOGRANT=13,
    CHECK=14, SETAMT=15, EMPTY=0,
)
CHK = dict(
    PREV_PAID=1, APPR_UNPAID=2, RECON=3, ELIGIBLE=4, APPROVE_TOK=5,
    DEFERRED=6, ERR_STALE=7, ERR_NOCERT=8, ERR_DUP=9, ERR_BADTOK=10,
    ERR_REL=11, ERR_FROZEN=12, REL_READY=13, PAY_LAST=14, PAY_TOK=15,
    WIN_SPENT=16, USED_SLOTS=17, YEAR_USED=18, TERM_USED=19, VCH_ACCEPT=20,
)
FAMILY = 7
FINAL = 1 << 15   # B 字段 16 位：bit15=终结回执，bit14:0=金额


def word(delay, typ, a=0, b=0):
    a &= 0xFFFF
    b &= 0xFFFF
    # 布局与 fixture trace 一致：delay[63:56] type[47:40] A[39:24] B[23:8]
    return ((delay & 0xFF) << 56) | ((typ & 0xFF) << 40) | (a << 24) | (b << 8)


def emit(rows, ev, a=0, b=0, delay=1):
    rows.append(word(delay, ev, a, b))


def write_hex(path, rows):
    # ROM_DEPTH=128，不足补零字
    rows = rows + [0] * (128 - len(rows))
    assert len(rows) == 128
    with open(path, "w") as f:
        for w in rows:
            f.write("%016x\n" % w)


def two_terms():
    r = []
    E = emit
    # 建立当前学期（学期1，学年1），与注册证明的学年学期标识一致
    E(r, EV["TERM"], 1, 1, delay=2)
    # 配置：年度 2000，学期子限额 600，默认窗口预算由参数给定
    E(r, EV["CONFIG"], 2000, 600)
    # 学期1 注册证明（学校 21），登记两名子女关系
    E(r, EV["CERT"], 21, 1)                 # A=学校 B=学期
    E(r, EV["REL"], 1, 0x01)                # 子女1 代际1 新增
    E(r, EV["REL"], 2, 0x01)                # 子女2 代际1 新增
    # 四项费用凭证（每项 100），学校确认后关系冻结
    for child, item in ((1, 10), (1, 11), (2, 12), (2, 13)):
        E(r, EV["SETAMT"], 100, 21)
        E(r, EV["VCH"], child, item)
    E(r, EV["CHECK"], CHK["USED_SLOTS"], 4)
    # 成员更新试图改写已确认子女1 -> 必须拒绝
    E(r, EV["REL"], 1, 0x02)
    E(r, EV["CHECK"], CHK["ERR_FROZEN"], 1)
    # 未确认子女3 可正常更新/删除
    E(r, EV["REL"], 3, 0x01)
    E(r, EV["CHECK"], CHK["REL_READY"], 1)
    # 核准前两笔（各100），令牌应为 101、102
    E(r, EV["APPROVE"], 1, 10)
    E(r, EV["CHECK"], CHK["APPROVE_TOK"], 100)
    E(r, EV["CHECK"], CHK["DEFERRED"], 0)
    E(r, EV["APPROVE"], 1, 11)
    E(r, EV["CHECK"], CHK["APPROVE_TOK"], 101)
    # 第三笔额度仍够（学期已用200，再来100<=600）
    E(r, EV["APPROVE"], 2, 12)
    E(r, EV["CHECK"], CHK["APPROVE_TOK"], 102)
    # 把学期额度推到上限：第四笔（100）后再核准重复项应暂缓
    E(r, EV["APPROVE"], 2, 13)
    E(r, EV["CHECK"], CHK["APPROVE_TOK"], 103)
    E(r, EV["CHECK"], CHK["TERM_USED"], 400)
    # 重复核准已处理项 -> 暂缓且不发新令牌
    E(r, EV["APPROVE"], 1, 10)
    E(r, EV["CHECK"], CHK["DEFERRED"], 1)
    # 窗口预算 250：只够分次拨付，槽序 项10=100、项11=100、项12=50
    E(r, EV["WINDOW"], 250)
    E(r, EV["CHECK"], CHK["WIN_SPENT"], 250)
    E(r, EV["CHECK"], CHK["PAY_LAST"], 50)
    E(r, EV["CHECK"], CHK["PAY_TOK"], 102)
    # 撤销尚未起付的第四项（令牌103）-> 只释放该项 100
    E(r, EV["REVOKE"], 103)
    E(r, EV["CHECK"], CHK["TERM_USED"], 300)
    # 第二窗口 200：项10/项11 已清，续付项12 剩余50，项13 已撤销不付
    E(r, EV["WINDOW"], 200)
    E(r, EV["CHECK"], CHK["WIN_SPENT"], 50)
    # 迟到撤销已通过窗口付清的项10（令牌100，已付100）
    # -> 保留历史付款，建立待核差额100，不退款、不释放
    E(r, EV["REVOKE"], 100)
    # 撤销后的学校迟到回执 -> 核销差额（RECON->RECON_D），不复活承诺、不报错
    E(r, EV["RCPT"], 100, 0, FINAL)
    # 家庭查询（学期1 视角）
    E(r, EV["QUERY"], FAMILY)
    E(r, EV["CHECK"], CHK["APPR_UNPAID"], 0)   # 窗口后当前学期承诺已付清
    E(r, EV["CHECK"], CHK["RECON"], 100)
    E(r, EV["CHECK"], CHK["ELIGIBLE"], 1)
    # 无效令牌撤销 -> 错误
    E(r, EV["REVOKE"], 999)
    E(r, EV["CHECK"], CHK["ERR_BADTOK"], 1)
    # ---- 紧邻切换到学期2（同学年）----
    E(r, EV["TERM"], 2, 0)
    # 跨学期旧证明（学期1）迟到：不占新学期名额
    E(r, EV["CERT"], 21, 1)
    E(r, EV["CHECK"], CHK["ERR_STALE"], 1)
    # 新学期注册证明 + 四项新费用
    E(r, EV["CERT"], 21, 2)
    for child, item in ((1, 20), (1, 21), (2, 22), (2, 23)):
        E(r, EV["SETAMT"], 150, 21)
        E(r, EV["VCH"], child, item)
    E(r, EV["CHECK"], CHK["USED_SLOTS"], 8)     # 双学期八项
    # 无证明学校的凭证应被拒
    E(r, EV["SETAMT"], 150, 22)
    E(r, EV["VCH"], 1, 24)
    E(r, EV["CHECK"], CHK["ERR_NOCERT"], 1)
    # 上学期查询口径：prev_paid 应等于学期1已付（项1=100,项2=100,项3=100,项4撤销=0）
    E(r, EV["QUERY"], FAMILY)
    E(r, EV["CHECK"], CHK["PREV_PAID"], 300)
    E(r, EV["CHECK"], CHK["RECON"], 100)
    # 核准学期2 第一项并在断电前发起窗口，断电后须续发不重复
    E(r, EV["APPROVE"], 1, 20)
    E(r, EV["CHECK"], CHK["APPROVE_TOK"], 104)
    E(r, EV["NOGRANT"], 3)                      # 通道先受阻
    E(r, EV["WINDOW"], 150)
    E(r, EV["CHECK"], CHK["PAY_LAST"], 150)
    E(r, EV["CHECK"], CHK["PAY_TOK"], 104)
    # 断电恢复：已核准承诺仍在，重新窗口不得重复支付已清项
    E(r, EV["POWER"], 5)
    E(r, EV["APPROVE"], 1, 21)
    E(r, EV["CHECK"], CHK["APPROVE_TOK"], 105)
    E(r, EV["WINDOW"], 500)
    E(r, EV["CHECK"], CHK["WIN_SPENT"], 150)    # 只付新核准项105
    E(r, EV["CHECK"], CHK["PAY_TOK"], 105)
    # 最终查询：学期2 已核准未付为 0；上学期已付仍 300
    E(r, EV["QUERY"], FAMILY)
    E(r, EV["CHECK"], CHK["PREV_PAID"], 300)
    E(r, EV["CHECK"], CHK["APPR_UNPAID"], 0)
    E(r, EV["CHECK"], CHK["ELIGIBLE"], 0)       # 8 槽已满
    return r


def boundary():
    """结付时序变化：窗口部分付款跨断电续付、超额回执差额、撤销与回执赛跑、跨学期不串账。"""
    r = []
    E = emit
    E(r, EV["TERM"], 1, 1, delay=2)
    E(r, EV["CONFIG"], 1000, 800)
    E(r, EV["CERT"], 31, 1)
    E(r, EV["REL"], 5, 0x01)
    E(r, EV["REL"], 6, 0x01)
    # 两项费用：项30=200（令牌100），项31=300（令牌101）
    E(r, EV["SETAMT"], 200, 31); E(r, EV["VCH"], 5, 30)
    E(r, EV["SETAMT"], 300, 31); E(r, EV["VCH"], 6, 31)
    E(r, EV["APPROVE"], 5, 30); E(r, EV["CHECK"], CHK["APPROVE_TOK"], 100)
    E(r, EV["APPROVE"], 6, 31); E(r, EV["CHECK"], CHK["APPROVE_TOK"], 101)
    # 窗口预算 250：项30 整付200，项31 仅付 50（余250），分次处理
    E(r, EV["WINDOW"], 250)
    E(r, EV["CHECK"], CHK["WIN_SPENT"], 250)
    E(r, EV["CHECK"], CHK["PAY_LAST"], 50)
    E(r, EV["CHECK"], CHK["PAY_TOK"], 101)
    # 断电恢复：已付不重复，续付项31 剩余250
    E(r, EV["POWER"], 4)
    E(r, EV["WINDOW"], 1000)
    E(r, EV["CHECK"], CHK["WIN_SPENT"], 250)
    E(r, EV["CHECK"], CHK["PAY_TOK"], 101)
    E(r, EV["QUERY"], FAMILY)
    E(r, EV["CHECK"], CHK["APPR_UNPAID"], 0)
    # 第三项 50（令牌102）：学校超额到账 70 -> 多付20 挂待核差额
    E(r, EV["SETAMT"], 50, 31); E(r, EV["VCH"], 5, 32)
    E(r, EV["APPROVE"], 5, 32); E(r, EV["CHECK"], CHK["APPROVE_TOK"], 102)
    E(r, EV["RCPT"], 102, 70, FINAL)            # 多付20
    E(r, EV["QUERY"], FAMILY)
    E(r, EV["CHECK"], CHK["RECON"], 20)
    # 切换学期后旧费用不串账：上学期已付 = 200+300+70
    E(r, EV["TERM"], 2, 0)
    E(r, EV["QUERY"], FAMILY)
    E(r, EV["CHECK"], CHK["PREV_PAID"], 570)
    E(r, EV["CHECK"], CHK["RECON"], 20)
    # 新学期无注册证明时凭证应被拒
    E(r, EV["SETAMT"], 90, 31); E(r, EV["VCH"], 5, 40)
    E(r, EV["CHECK"], CHK["ERR_NOCERT"], 1)
    return r


def main():
    out = sys.argv[1]
    os.makedirs(out, exist_ok=True)
    for name, fn in (("two_terms", two_terms), ("boundary", boundary)):
        rows = fn()
        if len(rows) > 128:
            raise SystemExit("%s needs %d rows > ROM_DEPTH 128" % (name, len(rows)))
        write_hex(os.path.join(out, name + ".hex"), rows)
        # 同时导出可读 CSV 便于复核
        with open(os.path.join(out, name + ".csv"), "w") as f:
            f.write("seq,delay,type,A,B\n")
            for i, w in enumerate(rows):
                f.write("%d,%d,%d,%d,%d\n" %
                        (i, (w >> 56) & 0xFF, (w >> 40) & 0xFF,
                         (w >> 8) & 0xFFFF, w & 0xFFFF))
        print("%s: %d events" % (name, len(rows)))


if __name__ == "__main__":
    main()
