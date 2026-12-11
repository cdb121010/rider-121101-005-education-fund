// 额度控制：年度总额度 + 学期子限额。核准即预占（构成对学校的付款承诺），
// 未核准申请可因额度不足暂缓；撤销未支付项时只释放该项余额。
// 组合给出可行性判定，提交脉冲一拍完成预占/释放。
// 已用额度与限额属于对账状态，断电保持（por_n）。
module edu_quota (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        por_n,

    input  wire        cfg_valid,
    input  wire [23:0] cfg_year_limit,
    input  wire [23:0] cfg_term_limit,

    input  wire        term_switch,
    input  wire [7:0]  new_term,

    // 组合可行性
    input  wire [7:0]  chk_term,
    input  wire [23:0] chk_amt,
    output wire        chk_ok,

    // 预占提交
    input  wire        reserve_req,
    input  wire [7:0]  reserve_term,
    input  wire [23:0] reserve_amt,

    // 撤销释放（仅未支付项；已支付部分不释放）
    input  wire        release_req,
    input  wire [7:0]  release_term,
    input  wire [23:0] release_amt,

    output reg  [23:0] year_used,
    output reg  [23:0] term_used,
    output reg  [23:0] year_limit_r,
    output reg  [23:0] term_limit_r,
    output reg  [7:0]  term_r
);
    wire [23:0] year_room = year_limit_r - year_used;
    wire [23:0] term_room = term_limit_r - term_used;

    assign chk_ok = (chk_term == term_r) ?
                        (chk_amt <= year_room && chk_amt <= term_room) :
                        (chk_amt <= year_room);

    always @(posedge clk or negedge por_n) begin
        if (!por_n) begin
            year_limit_r <= 24'd0;
            term_limit_r <= 24'd0;
            year_used    <= 24'd0;
            term_used    <= 24'd0;
            term_r       <= 8'd0;
        end else begin
            if (cfg_valid) begin
                year_limit_r <= cfg_year_limit;
                term_limit_r <= cfg_term_limit;
            end

            if (term_switch) begin
                term_r    <= new_term;
                term_used <= 24'd0;     // 学期子限额按学期重置
            end

            if (reserve_req) begin
                year_used <= year_used + reserve_amt;
                if (reserve_term == term_r)
                    term_used <= term_used + reserve_amt;
            end

            if (release_req) begin
                year_used <= (year_used >= release_amt) ?
                              year_used - release_amt : 24'd0;
                if (release_term == term_r)
                    term_used <= (term_used >= release_amt) ?
                                  term_used - release_amt : 24'd0;
            end
        end
    end
endmodule
