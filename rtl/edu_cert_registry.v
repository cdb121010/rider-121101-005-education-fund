// 学校学期注册证明登记表（独立接口到达，含学年与学期标识）。
// 费用凭证登记前必须命中同 (家庭,学校,学年,学期) 的注册证明。
// 跨学期到达的旧证明只登记但不属当前学期；学期切换后窗口外证明作废，
// 不得重新占用新学期名额。
// 数据面走上电复位 por_n（断电保持），脉冲输出走工作复位 rst_n。
module edu_cert_registry #(
    parameter DEPTH = 8,
    parameter AW = 3
)(
    input  wire        clk,
    input  wire        rst_n,   // 工作复位（断电脉冲）
    input  wire        por_n,   // 上电复位（仅全系统上电时拉低）

    input  wire        cert_valid,
    input  wire [7:0]  cert_family,
    input  wire [7:0]  cert_school,
    input  wire [7:0]  cert_year,
    input  wire [7:0]  cert_term,
    output reg         cert_accepted,
    output reg         cert_err_duplicate,
    output reg         cert_err_full,
    output wire        cert_dup_now,
    output wire        cert_full_now,

    // 费用凭证命中查询（精确四元组）
    input  wire [7:0]  q_family,
    input  wire [7:0]  q_school,
    input  wire [7:0]  q_year,
    input  wire [7:0]  q_term,
    output reg         q_match,

    // 资格聚合：该家庭在该学期是否存在任何有效注册证明
    input  wire [7:0]  e_family,
    input  wire [7:0]  e_term,
    output reg         term_exists,

    // 学期切换：保留 term >= keep_term 的证明
    input  wire        age_valid,
    input  wire [7:0]  keep_term
);
    reg [7:0] fam_r    [0:DEPTH-1];
    reg [7:0] school_r [0:DEPTH-1];
    reg [7:0] year_r   [0:DEPTH-1];
    reg [7:0]  term_r  [0:DEPTH-1];
    reg        used_r  [0:DEPTH-1];

    integer k, e;
    integer slot;
    reg dup_now, got_slot;

    // 组合查重与空槽（基于当前输入和现存数据）
    always @(*) begin
        dup_now  = 1'b0;
        got_slot = 1'b0;
        slot     = 0;
        for (k=0;k<DEPTH;k=k+1) begin
            if (used_r[k] && fam_r[k]==cert_family &&
                school_r[k]==cert_school &&
                year_r[k]==cert_year &&
                term_r[k]==cert_term)
                dup_now = 1'b1;
            if (!used_r[k] && !got_slot) begin
                got_slot = 1'b1;
                slot = k;
            end
        end
    end
    assign cert_dup_now  = dup_now;
    assign cert_full_now = !got_slot;

    // 数据面：上电复位，断电保持
    always @(posedge clk or negedge por_n) begin
        if (!por_n) begin
            for (k=0;k<DEPTH;k=k+1) used_r[k] <= 1'b0;
        end else begin
            if (age_valid) begin
                for (k=0;k<DEPTH;k=k+1)
                    if (used_r[k] && term_r[k] < keep_term)
                        used_r[k] <= 1'b0;
            end
            if (cert_valid && !dup_now && got_slot) begin
                used_r[slot]   <= 1'b1;
                fam_r[slot]    <= cert_family;
                school_r[slot] <= cert_school;
                year_r[slot]   <= cert_year;
                term_r[slot]   <= cert_term;
            end
        end
    end

    // 脉冲状态：工作复位
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            cert_accepted      <= 1'b0;
            cert_err_duplicate <= 1'b0;
            cert_err_full      <= 1'b0;
        end else begin
            cert_accepted      <= 1'b0;
            cert_err_duplicate <= 1'b0;
            cert_err_full      <= 1'b0;
            if (cert_valid) begin
                if (dup_now)
                    cert_err_duplicate <= 1'b1;
                else if (!got_slot)
                    cert_err_full <= 1'b1;
                else
                    cert_accepted <= 1'b1;
            end
        end
    end

    always @(*) begin
        q_match     = 1'b0;
        term_exists = 1'b0;
        for (e=0;e<DEPTH;e=e+1) begin
            if (used_r[e] && fam_r[e]==q_family &&
                school_r[e]==q_school && year_r[e]==q_year &&
                term_r[e]==q_term)
                q_match = 1'b1;
            if (used_r[e] && fam_r[e]==e_family && term_r[e]==e_term)
                term_exists = 1'b1;
        end
    end
endmodule
