// 教育基金拨付控制共享定义（Verilog-2005，可综合）
// 费用项记录共 12 个 32 位字 = 48 字节；两学期各四项，八项合计 384 字节 <= 512 字节。

`define EDU_W_REC   12        // 每条记录字数
`define EDU_REC_BYTES 48
`define EDU_TOTAL_BYTES 384
`define EDU_DEPTH   8         // 双学期窗口共八项
`define EDU_AW      3

// 记录内字段字索引
`define EDU_W_TOKEN   0
`define EDU_W_FAM     1
`define EDU_W_CHILD   2
`define EDU_W_ITEM    3
`define EDU_W_SCHOOL  4
`define EDU_W_TERM    5
`define EDU_W_AMT     6
`define EDU_W_APPR    7
`define EDU_W_PAID    8
`define EDU_W_DIFF    9
`define EDU_W_STATUS  10
`define EDU_W_SPARE   11

// 记录状态机
`define EDU_ST_FREE     3'd0   // 空槽
`define EDU_ST_VOUCHER  3'd1   // 费用凭证已登记，未核准
`define EDU_ST_APPROVED 3'd2   // 已核准（付款承诺），尚未起付
`define EDU_ST_PARTIAL  3'd3   // 部分付款，学校已到账
`define EDU_ST_PAID     3'd4   // 已足额到账
`define EDU_ST_REVOKED  3'd5   // 撤销时尚未支付，仅释放余额
`define EDU_ST_RECON    3'd6   // 撤销晚于付款，保留历史付款并挂待核差额
`define EDU_ST_RECON_D  3'd7   // 待核差额已核销

// 学校来件种类
`define EDU_KIND_CERT 2'd0     // 学期注册证明
`define EDU_KIND_VCH  2'd1     // 费用凭证
`define EDU_KIND_RCPT 2'd2     // 付款回执（部分/终结）
`define EDU_KIND_REV  2'd3     // 撤销

// 回执子类型
`define EDU_RCPT_PART  2'd0
`define EDU_RCPT_FINAL 2'd1

// 关系操作
`define EDU_REL_ADD 1'd1
`define EDU_REL_DEL 1'd0

// 顶层命令 FSM 编码
`define EDU_FSM_IDLE    4'd0
`define EDU_FSM_SCHOOL  4'd1
`define EDU_FSM_REL     4'd2
`define EDU_FSM_APPROVE 4'd3
`define EDU_FSM_REVOKE  4'd4
`define EDU_FSM_RECEIPT 4'd5
`define EDU_FSM_WINDOW  4'd6
`define EDU_FSM_TERM    4'd7
`define EDU_FSM_QUERY   4'd8
`define EDU_FSM_RESTART 4'd9

// 宽总线按字/位段取数的宏
`define EDU_WORD(rec, w) rec[(w)*32 +: 32]
`define EDU_FLD(rec, w, lo, wid) rec[(w)*32+(lo) +: (wid)]

// 直接在打包总线上按字段位宽取数（避免对部分选择再次索引）
`define EDU_TOK(rec)   rec[`EDU_W_TOKEN*32 +: 24]
`define EDU_FAM(rec)   rec[`EDU_W_FAM*32 +: 8]
`define EDU_CHILD(rec) rec[`EDU_W_CHILD*32 +: 8]
`define EDU_ITEM(rec)  rec[`EDU_W_ITEM*32 +: 8]
`define EDU_SCHOOL(rec) rec[`EDU_W_SCHOOL*32 +: 8]
`define EDU_TERM(rec)  rec[`EDU_W_TERM*32 +: 8]
`define EDU_AMT(rec)   rec[`EDU_W_AMT*32 +: 24]
`define EDU_APPR(rec)  rec[`EDU_W_APPR*32 +: 24]
`define EDU_PAID(rec)  rec[`EDU_W_PAID*32 +: 24]
`define EDU_DIFF(rec)  rec[`EDU_W_DIFF*32 +: 24]
`define EDU_ST(rec)    rec[`EDU_W_STATUS*32 +: 3]

// 字段位宽与偏移（集中声明，记录布局文档与 RTL 保持一致）
`define EDU_W_TERMID   8
`define EDU_W_YEAR     8
`define EDU_W_FAMID    8
`define EDU_W_CHILDID  8
`define EDU_W_ITEMID   8
`define EDU_W_SCHOOLID 8
`define EDU_W_AMOUNT   24
`define EDU_W_TOKENW   24
