// 费用项记录库：双学期窗口八项，每项 12 字（48 字节），总计 384 字节。
// 单写口、独立组合读口；令牌唯一键查找，另提供 (家庭,子女,费用项,学期) 业务键查找。
module edu_fee_store (
    input  wire        clk,
    input  wire        rst_n,   // 工作复位（不擦除记录）
    input  wire        por_n,   // 上电复位（仅全系统上电）

    input  wire        wr_en,
    input  wire [`EDU_AW-1:0] wr_idx,
    input  wire [32*`EDU_W_REC-1:0] wr_rec,

    input  wire [`EDU_AW-1:0] rd_idx,
    output wire [32*`EDU_W_REC-1:0] rec_by_idx,

    output wire [`EDU_AW-1:0] idx_by_token,
    output wire        hit_token,
    input  wire [23:0] token_in,

    output wire [`EDU_AW-1:0] idx_by_key,
    output wire        hit_key,
    input  wire [7:0]  key_family,
    input  wire [7:0]  key_child,
    input  wire [7:0]  key_item,
    input  wire [7:0]  key_term,

    output reg  [3:0]  used_cnt,
    output wire [`EDU_AW-1:0] free_idx,
    output wire        free_valid
);
    `include "edu_defs.vh"

    reg [31:0] mem [0:`EDU_DEPTH-1][0:`EDU_W_REC-1];
    integer i, j, s;

    // 同步写，仅写有效槽；FREE 写零时等价清空。数据面断电保持。
    always @(posedge clk or negedge por_n) begin
        if (!por_n) begin
            for (i=0;i<`EDU_DEPTH;i=i+1)
                for (j=0;j<`EDU_W_REC;j=j+1)
                    mem[i][j] <= 32'd0;
        end else if (wr_en) begin
            for (j=0;j<`EDU_W_REC;j=j+1)
                mem[wr_idx][j] <= `EDU_WORD(wr_rec, j);
        end
    end

    // 独立组合读口
    genvar g;
    generate for (g=0; g<`EDU_W_REC; g=g+1) begin : g_out
        assign rec_by_idx[g*32 +: 32] = mem[rd_idx][g];
    end endgenerate

    // 令牌查找与业务键查找（组合，并行比较全部槽）
    reg [`EDU_AW-1:0] t_idx, k_idx;
    reg t_hit, k_hit;
    always @(*) begin
        t_hit = 1'b0; t_idx = {`EDU_AW{1'b0}};
        k_hit = 1'b0; k_idx = {`EDU_AW{1'b0}};
        for (s=0; s<`EDU_DEPTH; s=s+1) begin
            if (mem[s][`EDU_W_STATUS][2:0] != `EDU_ST_FREE) begin
                if (mem[s][`EDU_W_TOKEN][23:0] == token_in && !t_hit) begin
                    t_hit = 1'b1; t_idx = s[`EDU_AW-1:0];
                end
                if (mem[s][`EDU_W_FAM][7:0]   == key_family &&
                    mem[s][`EDU_W_CHILD][7:0] == key_child &&
                    mem[s][`EDU_W_ITEM][7:0]  == key_item &&
                    mem[s][`EDU_W_TERM][7:0]  == key_term  && !k_hit) begin
                    k_hit = 1'b1; k_idx = s[`EDU_AW-1:0];
                end
            end
        end
    end
    assign idx_by_token = t_idx;
    assign hit_token    = t_hit;
    assign idx_by_key   = k_idx;
    assign hit_key      = k_hit;

    // 已占用槽计数与首个空槽（组合）
    reg [`EDU_AW-1:0] fidx;
    reg fvalid;
    always @(*) begin
        used_cnt = 4'd0;
        fvalid   = 1'b0;
        fidx     = {`EDU_AW{1'b0}};
        for (s=0; s<`EDU_DEPTH; s=s+1) begin
            if (mem[s][`EDU_W_STATUS][2:0] != `EDU_ST_FREE)
                used_cnt = used_cnt + 4'd1;
            else if (!fvalid) begin
                fvalid = 1'b1;
                fidx   = s[`EDU_AW-1:0];
            end
        end
    end
    assign free_idx   = fidx;
    assign free_valid = fvalid;
endmodule
