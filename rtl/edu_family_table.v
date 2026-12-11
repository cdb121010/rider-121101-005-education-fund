// 家庭成员关系表：成员资料可更新；一旦某子女关系被学校确认（费用凭证登记），
// 该子女关系即冻结，成员更新不能改写上个学期已确认凭证；槽位随学期老化解冻。
// 数据面走上电复位 por_n（断电保持），脉冲输出走工作复位 rst_n。
module edu_family_table #(
    parameter FAM_W = 8,
    parameter CHILD_W = 8,
    parameter DEPTH = 16,
    parameter AW = 4
)(
    input  wire              clk,
    input  wire              rst_n,
    input  wire              por_n,

    // 关系更新
    input  wire              rel_valid,
    input  wire [FAM_W-1:0]  rel_family,
    input  wire [CHILD_W-1:0] rel_child,
    input  wire [7:0]       rel_generation,
    input  wire              rel_op,          // 1=登记/更新, 0=删除
    output reg               rel_ready,
    output reg               rel_err_frozen,
    output reg               rel_err_full,

    // 学校确认冻结
    input  wire              freeze_valid,
    input  wire [FAM_W-1:0]  freeze_family,
    input  wire [CHILD_W-1:0] freeze_child,
    input  wire [7:0]       freeze_term,

    // 学期切换：早于 keep_term 的冻结记录解冻
    input  wire              age_valid,
    input  wire [7:0]       keep_term,

    // 查询
    input  wire [FAM_W-1:0]  q_family,
    input  wire [CHILD_W-1:0] q_child,
    output reg               q_exists,
    output reg [7:0]        q_generation,
    output reg               q_frozen
);
    reg [FAM_W-1:0]   fam_r [0:DEPTH-1];
    reg [CHILD_W-1:0] child_r [0:DEPTH-1];
    reg [7:0]         gen_r [0:DEPTH-1];
    reg [7:0]         fterm_r [0:DEPTH-1];
    reg               used_r [0:DEPTH-1];
    reg               frozen_r [0:DEPTH-1];

    integer k;

    // 组合查找（查询口）
    integer qidx;
    reg found;
    always @(*) begin
        found = 1'b0; qidx = 0;
        for (k=0;k<DEPTH;k=k+1)
            if (used_r[k] && fam_r[k]==q_family &&
                child_r[k]==q_child && !found) begin
                found = 1'b1; qidx = k;
            end
        q_exists     = found;
        q_generation = found ? gen_r[qidx] : 8'd0;
        q_frozen     = found && frozen_r[qidx];
    end

    // 数据面：断电保持
    always @(posedge clk or negedge por_n) begin
        if (!por_n) begin
            for (k=0;k<DEPTH;k=k+1) begin
                used_r[k]   <= 1'b0;
                frozen_r[k] <= 1'b0;
                fterm_r[k]  <= 8'd0;
            end
        end else begin
            if (age_valid) begin
                for (k=0;k<DEPTH;k=k+1)
                    if (used_r[k] && frozen_r[k] &&
                        fterm_r[k] < keep_term)
                        frozen_r[k] <= 1'b0;
            end

            if (freeze_valid) begin
                for (k=0;k<DEPTH;k=k+1)
                    if (used_r[k] && fam_r[k]==freeze_family &&
                        child_r[k]==freeze_child) begin
                        frozen_r[k] <= 1'b1;
                        fterm_r[k]  <= freeze_term;
                    end
            end

            if (rel_valid) begin : rel_update
                integer uidx, free_slot, e2;
                reg ufound, got;
                ufound = 1'b0; uidx = 0; got = 1'b0; free_slot = 0;
                for (e2=0;e2<DEPTH;e2=e2+1) begin
                    if (used_r[e2] && fam_r[e2]==rel_family &&
                        child_r[e2]==rel_child && !ufound) begin
                        ufound = 1'b1; uidx = e2;
                    end
                    if (!used_r[e2] && !got) begin
                        got = 1'b1; free_slot = e2;
                    end
                end
                if (ufound) begin
                    if (!frozen_r[uidx]) begin
                        if (rel_op == `EDU_REL_DEL)
                            used_r[uidx] <= 1'b0;
                        else
                            gen_r[uidx] <= rel_generation;
                    end
                end else if (rel_op == `EDU_REL_ADD && got) begin
                    used_r[free_slot]   <= 1'b1;
                    fam_r[free_slot]    <= rel_family;
                    child_r[free_slot]  <= rel_child;
                    gen_r[free_slot]    <= rel_generation;
                    frozen_r[free_slot] <= 1'b0;
                    fterm_r[free_slot]  <= 8'd0;
                end
            end
        end
    end

    // 脉冲输出：工作复位
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            rel_ready      <= 1'b0;
            rel_err_frozen <= 1'b0;
            rel_err_full   <= 1'b0;
        end else begin
            rel_ready      <= 1'b0;
            rel_err_frozen <= 1'b0;
            rel_err_full   <= 1'b0;
            if (rel_valid) begin : rel_resp
                integer k2, k3;
                reg f2, anyfree;
                f2 = 1'b0;
                for (k2=0;k2<DEPTH;k2=k2+1)
                    if (used_r[k2] && fam_r[k2]==rel_family &&
                        child_r[k2]==rel_child) begin
                        f2 = 1'b1;
                        if (frozen_r[k2]) rel_err_frozen <= 1'b1;
                        else rel_ready <= 1'b1;
                    end
                if (!f2) begin
                    if (rel_op == `EDU_REL_ADD) begin
                        anyfree = 1'b0;
                        for (k3=0;k3<DEPTH;k3=k3+1)
                            if (!used_r[k3]) anyfree = 1'b1;
                        if (anyfree) rel_ready <= 1'b1;
                        else rel_err_full <= 1'b1;
                    end else begin
                        rel_ready <= 1'b1;   // 删除不存在条目：幂等
                    end
                end
            end
        end
    end
endmodule
