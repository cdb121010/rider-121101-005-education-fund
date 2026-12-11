// 产品仿真事件编码（沿用 fixture 的 64 位字格式：delay/type/A/B）。
// 协议已定义 1..7；产品级来件需要更多字段，故在 8 起扩充，语义见 docs/sim_events.md。
`define EV_CERT      8'd1    // A=学校, B=学期标识（年份由 TB 当前学年配合）
`define EV_REL       8'd2    // A=子女, B=代际/操作（B[7]=1 删除，低 7 位为代际）
`define EV_APPROVE   8'd3    // A=子女, B=费用项
`define EV_RCPT      8'd4    // A=令牌, B[15]=1 终结回执, B[14:0]=金额
`define EV_REVOKE    8'd5    // A=令牌, B=0
`define EV_TERM      8'd6    // A=新学期号, B=新学年（0 表示学年不变）
`define EV_QUERY     8'd7    // A=家庭, B=0
`define EV_VCH       8'd8    // A=子女, B=费用项（金额/学校/学期取自配套字段）
`define EV_WINDOW    8'd9    // A=窗口预算（0 用默认）, B=0
`define EV_CONFIG    8'd10   // A=年度额度, B=学期子限额（默认窗口预算单独参数）
`define EV_POWER     8'd11   // A=断电保持拍数, B=0
`define EV_GRANT     8'd12   // A=1 立即握手付款, B=0
`define EV_NOGRANT   8'd13   // A=保持不握手拍数, B=0（模拟付款通道受阻）
`define EV_CHECK     8'd14   // A=检查项编号, B=期望值
`define EV_SETAMT    8'd15   // A=金额（暂存，供下一条凭证使用）, B=学校
`define EV_EMPTY     8'd0    // 空字，结束本批

// EV_CHECK 检查项编号（A 字段）
`define CHK_PREV_PAID    16'd1
`define CHK_APPR_UNPAID  16'd2
`define CHK_RECON        16'd3
`define CHK_ELIGIBLE     16'd4
`define CHK_APPROVE_TOK  16'd5   // B=期望最近核准令牌
`define CHK_DEFERRED     16'd6   // B=1 期望暂缓
`define CHK_ERR_STALE    16'd7
`define CHK_ERR_NOCERT   16'd8
`define CHK_ERR_DUP      16'd9
`define CHK_ERR_BADTOK   16'd10
`define CHK_ERR_REL      16'd11
`define CHK_ERR_FROZEN   16'd12
`define CHK_REL_READY    16'd13
`define CHK_PAY_LAST     16'd14  // B=期望最近付款金额
`define CHK_PAY_TOK      16'd15  // B=期望最近付款令牌
`define CHK_WIN_SPENT    16'd16
`define CHK_USED_SLOTS   16'd17
`define CHK_YEAR_USED    16'd18
`define CHK_TERM_USED    16'd19
`define CHK_VCH_ACCEPT   16'd20  // B=1 期望 sch_ready 且无错误
