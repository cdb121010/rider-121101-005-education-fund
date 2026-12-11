// 付款令牌分配器：24 位递增编号；接近回绕边界时拒绝再发。
// 协议要求：超过 24 位编号回绕前，所有相关费用凭证须确认结清。
// 已发编号属于对账状态，断电保持（por_n），避免恢复后重号。
module edu_token_alloc #(
    parameter [23:0] TOKEN_BASE = 24'd20
)(
    input  wire        clk,
    input  wire        rst_n,
    input  wire        por_n,
    input  wire        alloc,
    output reg  [23:0] token_out,
    output reg         token_valid,
    output reg         wrap_err
);
    // 计数器：保持域
    always @(posedge clk or negedge por_n) begin
        if (!por_n)
            token_out <= TOKEN_BASE;
        else if (alloc && token_out != 24'hFFFFFF)
            token_out <= token_out + 24'd1;
    end

    // 脉冲：工作复位
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            token_valid <= 1'b0;
            wrap_err    <= 1'b0;
        end else begin
            token_valid <= 1'b0;
            wrap_err    <= 1'b0;
            if (alloc) begin
                if (token_out == 24'hFFFFFF)
                    wrap_err <= 1'b1;        // 回绕前必须先结清
                else
                    token_valid <= 1'b1;
            end
        end
    end
endmodule
