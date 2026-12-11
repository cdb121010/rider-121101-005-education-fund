// =====================================================================
// 骑手家庭教育基金：学期资格与分段拨付控制顶层
//  - 学校注册证明 / 费用凭证 / 付款回执 / 撤销 经独立学校接口分种类到达
//  - 家庭关系独立接口；学校确认后的关系冻结，成员更新不可改写
//  - 有限分段支付窗口；已核准即付款承诺，窗口内按槽序分次拨付
//  - 撤销未支付项只释放余额；撤销晚于付款则保留历史并挂待核差额
//  - 跨学期旧证明不得占用新学期名额；断电恢复续发已核准付款、不重复支付
//  - 查询：上学期已付 / 已核准未付 / 待核销 / 本学期可申请
// 全同步、无锁存器；所有外部查找均为“寄存查找键 -> 下一拍采样结果”。
// =====================================================================
module edu_disbursement #(
    parameter [23:0] TOKEN_BASE = 24'd20,
    parameter [7:0]  FAMILY_ID  = 8'd7
)(
    input  wire        clk,
    input  wire        rst_n,          // 0=断电工作复位（控制面清零，数据面保持）
    input  wire        por_n,          // 0=上电复位（连数据面，仅全系统上电拉低）

    // 配置输入（年度总额度、学期子限额、默认窗口额度）
    input  wire        cfg_valid,
    input  wire [23:0] cfg_year_limit,
    input  wire [23:0] cfg_term_limit,
    input  wire [23:0] cfg_window_budget,

    // 学校独立接口（证明/凭证/回执/撤销共用，以 kind 区分）
    input  wire [1:0]  sch_kind,
    input  wire        sch_valid,
    input  wire [7:0]  sch_family,
    input  wire [7:0]  sch_child,
    input  wire [7:0]  sch_item,
    input  wire [7:0]  sch_school,
    input  wire [7:0]  sch_year,
    input  wire [7:0]  sch_term,
    input  wire [23:0] sch_amount,
    input  wire [23:0] sch_token,
    input  wire [1:0]  sch_rcpt_kind,
    output reg         sch_ready,
    output reg         err_badtoken,
    output reg         err_duplicate,
    output reg         err_nocert,
    output reg         err_stale,
    output reg         err_full,
    output reg         err_rel,

    // 家庭关系独立接口
    input  wire        rel_valid,
    input  wire [7:0]  rel_family,
    input  wire [7:0]  rel_child,
    input  wire [7:0]  rel_generation,
    input  wire        rel_op,
    output wire        rel_ready,
    output wire        rel_err_frozen,
    output wire        rel_err_full,

    // 学期切换
    input  wire        term_valid,
    input  wire [7:0]  term_id,

    // 费用核准
    input  wire        appr_valid,
    input  wire [7:0]  appr_child,
    input  wire [7:0]  appr_item,
    output reg         appr_ready,
    output reg         appr_deferred,
    output reg [23:0]  appr_token,

    // 分段支付窗口
    input  wire        win_valid,
    input  wire [23:0] win_budget,
    output reg         win_done,
    output reg [23:0] win_spent,

    // 对学校付款输出
    output reg         pay_valid,
    output reg  [23:0] pay_token,
    output reg  [23:0] pay_amount,
    output reg  [7:0]  pay_school,
    input  wire        pay_grant,

    // 家庭查询
    input  wire        q_valid,
    input  wire [7:0]  q_family,
    output reg         q_ready,
    output reg  [23:0] q_prev_paid,
    output reg  [23:0] q_appr_unpaid,
    output reg  [23:0] q_recon,
    output reg         q_eligible
);
    `include "edu_defs.vh"

    // ---------------- 配置与学期 ----------------
    reg [23:0] default_budget;
    reg [7:0]  cur_term, prev_term;

    // ---------------- 费用库 ----------------
    reg        store_we;
    reg [`EDU_AW-1:0] store_widx, store_ridx;
    reg [32*`EDU_W_REC-1:0] store_wrec;
    wire [32*`EDU_W_REC-1:0] store_rrec;
    reg [23:0] tok_lookup;
    wire [`EDU_AW-1:0] idx_tok, idx_key, free_idx;
    wire       hit_tok, hit_key, free_valid;
    reg [7:0]  key_fam, key_child, key_item, key_term;
    wire [3:0] used_cnt;

    edu_fee_store u_store (
        .clk(clk), .rst_n(rst_n), .por_n(por_n),
        .wr_en(store_we), .wr_idx(store_widx), .wr_rec(store_wrec),
        .rd_idx(store_ridx), .rec_by_idx(store_rrec),
        .idx_by_token(idx_tok), .hit_token(hit_tok), .token_in(tok_lookup),
        .idx_by_key(idx_key), .hit_key(hit_key),
        .key_family(key_fam), .key_child(key_child),
        .key_item(key_item), .key_term(key_term),
        .used_cnt(used_cnt), .free_idx(free_idx), .free_valid(free_valid)
    );

    // ---------------- 注册证明 ----------------
    reg        cert_wr;
    reg [7:0]  cert_qfam, cert_qschool, cert_qyear, cert_qterm;
    reg [7:0]  cert_efam, cert_eterm;
    wire       cert_match, term_exists;
    wire       cert_accepted, cert_dup, cert_full;
    wire       cert_dup_now, cert_full_now;
    reg        age_valid;
    reg [7:0]  keep_term;

    edu_cert_registry u_cert (
        .clk(clk), .rst_n(rst_n), .por_n(por_n),
        .cert_valid(cert_wr),
        .cert_family(sch_family), .cert_school(sch_school),
        .cert_year(sch_year), .cert_term(sch_term),
        .cert_accepted(cert_accepted),
        .cert_err_duplicate(cert_dup), .cert_err_full(cert_full),
        .cert_dup_now(cert_dup_now), .cert_full_now(cert_full_now),
        .q_family(cert_qfam), .q_school(cert_qschool),
        .q_year(cert_qyear), .q_term(cert_qterm),
        .q_match(cert_match),
        .e_family(cert_efam), .e_term(cert_eterm),
        .term_exists(term_exists),
        .age_valid(age_valid), .keep_term(keep_term)
    );

    // ---------------- 家庭关系 ----------------
    reg        freeze_valid;
    reg [7:0]  freeze_fam, freeze_child, freeze_term;
    wire       fam_exists, fam_frozen;
    wire [7:0] fam_gen;

    edu_family_table #(.DEPTH(16), .AW(4)) u_fam (
        .clk(clk), .rst_n(rst_n), .por_n(por_n),
        .rel_valid(rel_valid), .rel_family(rel_family),
        .rel_child(rel_child), .rel_generation(rel_generation),
        .rel_op(rel_op),
        .rel_ready(rel_ready),
        .rel_err_frozen(rel_err_frozen), .rel_err_full(rel_err_full),
        .freeze_valid(freeze_valid),
        .freeze_family(freeze_fam), .freeze_child(freeze_child),
        .freeze_term(freeze_term),
        .age_valid(age_valid), .keep_term(keep_term),
        .q_family(key_fam), .q_child(key_child),
        .q_exists(fam_exists), .q_generation(fam_gen),
        .q_frozen(fam_frozen)
    );

    // ---------------- 令牌 ----------------
    reg         tok_alloc;
    wire [23:0] new_token;
    wire        tok_valid, tok_wrap;
    edu_token_alloc #(.TOKEN_BASE(TOKEN_BASE)) u_tok (
        .clk(clk), .rst_n(rst_n), .por_n(por_n),
        .alloc(tok_alloc), .token_out(new_token),
        .token_valid(tok_valid), .wrap_err(tok_wrap)
    );

    // ---------------- 额度 ----------------
    reg        q_reserve, q_release;
    reg [7:0]  q_term, rel_term;
    reg [23:0] q_amt, rel_amt;
    // 组合可行性：核准时读口已稳定，直接取当前学期与凭证金额
    wire [7:0]  chk_term_w = cur_term;
    wire [23:0] chk_amt_w  = `EDU_AMT(store_rrec);
    wire       chk_ok;
    wire [23:0] year_used, term_used, yl, tl;
    wire [7:0] quota_term;
    edu_quota u_quota (
        .clk(clk), .rst_n(rst_n), .por_n(por_n),
        .cfg_valid(cfg_valid),
        .cfg_year_limit(cfg_year_limit),
        .cfg_term_limit(cfg_term_limit),
        .term_switch(term_valid), .new_term(term_id),
        .chk_term(chk_term_w), .chk_amt(chk_amt_w), .chk_ok(chk_ok),
        .reserve_req(q_reserve), .reserve_term(q_term),
        .reserve_amt(q_amt),
        .release_req(q_release), .release_term(rel_term),
        .release_amt(rel_amt),
        .year_used(year_used), .term_used(term_used),
        .year_limit_r(yl), .term_limit_r(tl),
        .term_r(quota_term)
    );

    // ---------------- FSM ----------------
    localparam [4:0]
        S_IDLE      = 5'd0,
        S_CERT_DO   = 5'd1,
        S_VCH_CHK   = 5'd2,
        S_VCH_DO    = 5'd3,
        S_APPR_CHK  = 5'd4,
        S_APPR_RD   = 5'd5,
        S_APPR_DO   = 5'd6,
        S_REV_CHK   = 5'd7,
        S_REV_RD    = 5'd8,
        S_REV_DO    = 5'd9,
        S_RCPT_CHK  = 5'd10,
        S_RCPT_RD   = 5'd11,
        S_RCPT_DO   = 5'd12,
        S_WIN_SCAN  = 5'd13,
        S_WIN_DEC   = 5'd14,
        S_WIN_WAIT  = 5'd15,
        S_WIN_COMMIT= 5'd16,
        S_TERM_DO   = 5'd17,
        S_QUERY     = 5'd18;

    reg [4:0] state;
    // scan_idx 需要表示 0..EDU_DEPTH(含终止值)，故比槽地址宽 1 位
    reg [`EDU_AW:0]   scan_idx;
    reg [`EDU_AW-1:0] work_idx;
    reg [23:0] win_left;
    reg        win_active;
    reg [32*`EDU_W_REC-1:0] work_rec;
    reg [23:0] work_pay;

    // 字段提取（工作记录）
    wire [23:0] r_token  = `EDU_TOK(work_rec);
    wire [7:0]  r_fam    = `EDU_FAM(work_rec);
    wire [7:0]  r_child  = `EDU_CHILD(work_rec);
    wire [7:0]  r_school = `EDU_SCHOOL(work_rec);
    wire [7:0]  r_term   = `EDU_TERM(work_rec);
    wire [23:0] r_amt    = `EDU_AMT(work_rec);
    wire [23:0] r_appr   = `EDU_APPR(work_rec);
    wire [23:0] r_paid   = `EDU_PAID(work_rec);
    wire [2:0]  r_status = `EDU_ST(work_rec);

    // 查询扫描
    reg [3:0] q_cnt;
    reg [23:0] sum_prev, sum_appr, sum_recon;

    // 窗口当前槽（直接取读口）
    wire [2:0]  rd_status = `EDU_ST(store_rrec);
    wire [23:0] rd_appr   = `EDU_APPR(store_rrec);
    wire [23:0] rd_paid   = `EDU_PAID(store_rrec);
    wire [23:0] rd_outst  = rd_appr - rd_paid;
    wire        rd_payable = (rd_status == `EDU_ST_APPROVED ||
                              rd_status == `EDU_ST_PARTIAL) && rd_appr > rd_paid;

    // 保持域：默认窗口预算断电不丢。
    // 学期号 cur_term/prev_term 由控制 FSM 唯一驱动，但其异步复位接 por_n（见下）。
    always @(posedge clk or negedge por_n) begin
        if (!por_n) begin
            default_budget <= 24'd0;
        end else begin
            if (cfg_valid)
                default_budget <= cfg_window_budget;
        end
    end

    // 学期号保持寄存器：控制面唯一驱动，异步上电复位（断电保持）
    always @(posedge clk or negedge por_n) begin
        if (!por_n) begin
            cur_term  <= 8'd0;
            prev_term <= 8'd0;
        end else if (term_valid) begin
            prev_term <= cur_term;
            cur_term  <= term_id;
        end
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state          <= S_IDLE;
            sch_ready      <= 1'b0;
            appr_ready     <= 1'b0;
            appr_deferred  <= 1'b0;
            appr_token     <= 24'd0;
            win_done       <= 1'b0;
            win_spent      <= 24'd0;
            win_left       <= 24'd0;
            win_active     <= 1'b0;
            pay_valid      <= 1'b0;
            pay_token      <= 24'd0;
            pay_amount     <= 24'd0;
            pay_school     <= 8'd0;
            q_ready        <= 1'b0;
            q_prev_paid    <= 24'd0;
            q_appr_unpaid  <= 24'd0;
            q_recon        <= 24'd0;
            q_eligible     <= 1'b0;
            store_we       <= 1'b0;
            store_widx     <= {`EDU_AW{1'b0}};
            store_ridx     <= {`EDU_AW{1'b0}};
            store_wrec     <= {(32*`EDU_W_REC){1'b0}};
            work_rec       <= {(32*`EDU_W_REC){1'b0}};
            work_idx       <= {`EDU_AW{1'b0}};
            work_pay       <= 24'd0;
            tok_lookup     <= 24'd0;
            key_fam        <= 8'd0;
            key_child      <= 8'd0;
            key_item       <= 8'd0;
            key_term       <= 8'd0;
            cert_wr        <= 1'b0;
            cert_qfam      <= 8'd0;
            cert_qschool   <= 8'd0;
            cert_qyear     <= 8'd0;
            cert_qterm     <= 8'd0;
            cert_efam      <= 8'd0;
            cert_eterm     <= 8'd0;
            age_valid      <= 1'b0;
            keep_term      <= 8'd0;
            freeze_valid   <= 1'b0;
            freeze_fam     <= 8'd0;
            freeze_child   <= 8'd0;
            freeze_term    <= 8'd0;
            tok_alloc      <= 1'b0;
            q_reserve      <= 1'b0;
            q_release      <= 1'b0;
            q_term         <= 8'd0;
            q_amt          <= 24'd0;
            rel_amt        <= 24'd0;
            rel_term       <= 8'd0;
            scan_idx       <= {(`EDU_AW+1){1'b0}};
            q_cnt          <= 4'd0;
            sum_prev       <= 24'd0;
            sum_appr       <= 24'd0;
            sum_recon      <= 24'd0;
            err_badtoken   <= 1'b0;
            err_duplicate  <= 1'b0;
            err_nocert     <= 1'b0;
            err_stale      <= 1'b0;
            err_full       <= 1'b0;
            err_rel        <= 1'b0;
        end else begin
            // 默认脉冲
            sch_ready    <= 1'b0;
            appr_ready   <= 1'b0;
            appr_deferred<= 1'b0;
            win_done     <= 1'b0;
            q_ready      <= 1'b0;
            cert_wr      <= 1'b0;
            age_valid    <= 1'b0;
            freeze_valid <= 1'b0;
            tok_alloc    <= 1'b0;
            q_reserve    <= 1'b0;
            q_release    <= 1'b0;
            store_we     <= 1'b0;
            err_badtoken <= 1'b0;
            err_duplicate<= 1'b0;
            err_nocert   <= 1'b0;
            err_stale    <= 1'b0;
            err_full     <= 1'b0;
            err_rel      <= 1'b0;

            case (state)
            // ================================= IDLE 仲裁
            S_IDLE: begin
                if (term_valid) begin
                    state     <= S_TERM_DO;
                    age_valid <= 1'b1;
                    keep_term <= term_id;
                end else if (sch_valid) begin
                    case (sch_kind)
                        `EDU_KIND_CERT: state <= S_CERT_DO;
                        `EDU_KIND_VCH:  state <= S_VCH_CHK;
                        `EDU_KIND_REV:  state <= S_REV_CHK;
                        `EDU_KIND_RCPT: state <= S_RCPT_CHK;
                        default:        state <= S_CERT_DO;
                    endcase
                end else if (appr_valid) begin
                    state <= S_APPR_CHK;
                end else if (win_valid) begin
                    state      <= S_WIN_SCAN;
                    win_left   <= (win_budget == 24'd0) ? default_budget : win_budget;
                    win_spent  <= 24'd0;
                    win_active <= 1'b1;
                    scan_idx   <= {(`EDU_AW+1){1'b0}};
                end else if (q_valid) begin
                    state     <= S_QUERY;
                    q_cnt     <= 4'd0;
                    store_ridx<= {`EDU_AW{1'b0}};
                    sum_prev  <= 24'd0;
                    sum_appr  <= 24'd0;
                    sum_recon <= 24'd0;
                    cert_efam <= q_family;
                    cert_eterm<= cur_term;
                end
            end

            S_TERM_DO: state <= S_IDLE;

            // ================================= 注册证明
            S_CERT_DO: begin
                if (sch_term != cur_term) begin
                    err_stale <= 1'b1;
                    sch_ready <= 1'b1;
                    state     <= S_IDLE;
                end else begin
                    cert_wr   <= 1'b1;
                    sch_ready <= 1'b1;
                    if (cert_dup_now)  err_duplicate <= 1'b1;
                    if (cert_full_now) err_full      <= 1'b1;
                    state     <= S_IDLE;
                end
            end

            // ================================= 费用凭证：寄存全部查找键
            S_VCH_CHK: begin
                cert_qfam    <= sch_family;
                cert_qschool <= sch_school;
                cert_qyear   <= sch_year;
                cert_qterm   <= sch_term;
                key_fam      <= sch_family;
                key_child    <= sch_child;
                key_item     <= sch_item;
                key_term     <= sch_term;
                state        <= S_VCH_DO;
            end

            S_VCH_DO: begin
                if (sch_term != cur_term) begin
                    err_stale <= 1'b1;
                    sch_ready <= 1'b1;
                    state     <= S_IDLE;
                end else if (!cert_match) begin
                    err_nocert <= 1'b1;
                    sch_ready  <= 1'b1;
                    state      <= S_IDLE;
                end else if (!fam_exists) begin
                    err_rel    <= 1'b1;
                    sch_ready  <= 1'b1;
                    state      <= S_IDLE;
                end else if (hit_key) begin
                    err_duplicate <= 1'b1;
                    sch_ready     <= 1'b1;
                    state         <= S_IDLE;
                end else if (!free_valid) begin
                    err_full   <= 1'b1;
                    sch_ready  <= 1'b1;
                    state      <= S_IDLE;
                end else begin
                    store_wrec <= {(32*`EDU_W_REC){1'b0}};
                    `EDU_WORD(store_wrec, `EDU_W_FAM)    <= {24'd0, sch_family};
                    `EDU_WORD(store_wrec, `EDU_W_CHILD)  <= {24'd0, sch_child};
                    `EDU_WORD(store_wrec, `EDU_W_ITEM)   <= {24'd0, sch_item};
                    `EDU_WORD(store_wrec, `EDU_W_SCHOOL) <= {24'd0, sch_school};
                    `EDU_WORD(store_wrec, `EDU_W_TERM)   <= {24'd0, sch_term};
                    `EDU_WORD(store_wrec, `EDU_W_AMT)    <= {8'd0, sch_amount};
                    `EDU_WORD(store_wrec, `EDU_W_STATUS) <= {29'd0, `EDU_ST_VOUCHER};
                    store_widx   <= free_idx;
                    store_we     <= 1'b1;
                    freeze_valid <= 1'b1;
                    freeze_fam   <= sch_family;
                    freeze_child <= sch_child;
                    freeze_term  <= sch_term;
                    sch_ready    <= 1'b1;
                    state        <= S_IDLE;
                end
            end

            // ================================= 核准：业务键查找 -> 读等待 -> 判定
            S_APPR_CHK: begin
                key_fam   <= FAMILY_ID;
                key_child <= appr_child;
                key_item  <= appr_item;
                key_term  <= cur_term;
                state     <= S_APPR_RD;
            end

            S_APPR_RD: begin
                // 本拍 hit_key/store_rrec 已稳定；定向读口到命中槽
                if (!hit_key) begin
                    appr_ready    <= 1'b1;
                    appr_deferred <= 1'b1;
                    state         <= S_IDLE;
                end else begin
                    store_ridx <= idx_key;
                    work_idx   <= idx_key;
                    state      <= S_APPR_DO;
                end
            end

            S_APPR_DO: begin
                // 读口为本凭证记录，chk_ok 为组合额度判定
                work_rec <= store_rrec;
                if (`EDU_ST(store_rrec) != `EDU_ST_VOUCHER) begin
                    appr_ready    <= 1'b1;
                    appr_deferred <= 1'b1;      // 不重复核准
                    state         <= S_IDLE;
                end else if (!chk_ok || tok_wrap) begin
                    // 额度不足：第二笔暂缓，已提交学校的承诺不被挪用
                    appr_ready    <= 1'b1;
                    appr_deferred <= 1'b1;
                    state         <= S_IDLE;
                end else begin
                    tok_alloc <= 1'b1;
                    q_reserve <= 1'b1;
                    q_term    <= cur_term;
                    q_amt     <= `EDU_AMT(store_rrec);
                    store_wrec <= store_rrec;
                    `EDU_WORD(store_wrec, `EDU_W_TOKEN)  <= {8'd0, new_token};
                    `EDU_WORD(store_wrec, `EDU_W_APPR)   <=
                        `EDU_WORD(store_rrec, `EDU_W_AMT);
                    `EDU_WORD(store_wrec, `EDU_W_STATUS) <= {29'd0, `EDU_ST_APPROVED};
                    store_widx <= work_idx;
                    store_we   <= 1'b1;
                    appr_token <= new_token;
                    appr_ready <= 1'b1;
                    state      <= S_IDLE;
                end
            end

            // ================================= 撤销：令牌查找 -> 读等待 -> 判定
            S_REV_CHK: begin
                tok_lookup <= sch_token;
                state      <= S_REV_RD;
            end

            S_REV_RD: begin
                if (!hit_tok) begin
                    err_badtoken <= 1'b1;
                    sch_ready    <= 1'b1;
                    state        <= S_IDLE;
                end else begin
                    store_ridx <= idx_tok;
                    state      <= S_REV_DO;
                end
            end

            S_REV_DO: begin
                if (`EDU_PAID(store_rrec) == 24'd0 &&
                    (`EDU_ST(store_rrec) == `EDU_ST_APPROVED ||
                     `EDU_ST(store_rrec) == `EDU_ST_VOUCHER)) begin
                    // 尚未支付撤销：只释放该项余额
                    store_wrec <= store_rrec;
                    `EDU_WORD(store_wrec, `EDU_W_STATUS) <= {29'd0, `EDU_ST_REVOKED};
                    store_widx <= store_ridx;
                    store_we   <= 1'b1;
                    q_release  <= 1'b1;
                    rel_amt    <= `EDU_APPR(store_rrec);
                    rel_term   <= `EDU_TERM(store_rrec);
                    sch_ready  <= 1'b1;
                    state      <= S_IDLE;
                end else if (`EDU_ST(store_rrec) == `EDU_ST_REVOKED ||
                             `EDU_ST(store_rrec) == `EDU_ST_RECON ||
                             `EDU_ST(store_rrec) == `EDU_ST_RECON_D) begin
                    // 重复撤销/已挂账：拒绝，不重复释放、不改历史
                    err_badtoken <= 1'b1;
                    sch_ready    <= 1'b1;
                    state        <= S_IDLE;
                end else begin
                    // 撤销晚于实际付款（PARTIAL/PAID）：保留历史付款，建立待核差额
                    store_wrec <= store_rrec;
                    `EDU_WORD(store_wrec, `EDU_W_STATUS) <= {29'd0, `EDU_ST_RECON};
                    `EDU_WORD(store_wrec, `EDU_W_DIFF)   <=
                        `EDU_WORD(store_rrec, `EDU_W_PAID);
                    store_widx <= store_ridx;
                    store_we   <= 1'b1;
                    sch_ready  <= 1'b1;
                    state      <= S_IDLE;
                end
            end

            // ================================= 回执：令牌查找 -> 读等待 -> 记账
            S_RCPT_CHK: begin
                tok_lookup <= sch_token;
                state      <= S_RCPT_RD;
            end

            S_RCPT_RD: begin
                if (!hit_tok) begin
                    err_badtoken <= 1'b1;
                    sch_ready    <= 1'b1;
                    state        <= S_IDLE;
                end else begin
                    store_ridx <= idx_tok;
                    state      <= S_RCPT_DO;
                end
            end

            S_RCPT_DO: begin
                if (rd_status == `EDU_ST_RECON) begin
                    // 撤销后迟到回执：核销差额，不复活付款承诺
                    store_wrec <= store_rrec;
                    `EDU_WORD(store_wrec, `EDU_W_STATUS) <= {29'd0, `EDU_ST_RECON_D};
                    store_widx <= store_ridx;
                    store_we   <= 1'b1;
                    sch_ready  <= 1'b1;
                    state      <= S_IDLE;
                end else if (rd_status != `EDU_ST_APPROVED &&
                             rd_status != `EDU_ST_PARTIAL) begin
                    err_badtoken <= 1'b1;
                    sch_ready    <= 1'b1;
                    state        <= S_IDLE;
                end else begin
                    begin : rcpt_block
                        reg [23:0] new_paid, over;
                        new_paid = rd_paid + sch_amount;
                        over     = (new_paid > rd_appr) ? (new_paid - rd_appr) : 24'd0;
                        store_wrec <= store_rrec;
                        `EDU_WORD(store_wrec, `EDU_W_PAID) <= {8'd0, new_paid};
                        if (over != 24'd0) begin
                            // 超额到账：超出部分挂待核差额并进入核销态，待人工核对
                            `EDU_WORD(store_wrec, `EDU_W_DIFF)   <= {8'd0, over};
                            `EDU_WORD(store_wrec, `EDU_W_STATUS) <= {29'd0, `EDU_ST_RECON};
                        end else if (sch_rcpt_kind == `EDU_RCPT_FINAL || new_paid >= rd_appr)
                            `EDU_WORD(store_wrec, `EDU_W_STATUS) <= {29'd0, `EDU_ST_PAID};
                        else
                            `EDU_WORD(store_wrec, `EDU_W_STATUS) <= {29'd0, `EDU_ST_PARTIAL};
                    end
                    store_widx <= store_ridx;
                    store_we   <= 1'b1;
                    sch_ready  <= 1'b1;
                    state      <= S_IDLE;
                end
            end

            // ================================= 支付窗口
            S_WIN_SCAN: begin
                pay_valid <= 1'b0;
                if (!win_active || scan_idx == `EDU_DEPTH) begin
                    win_active <= 1'b0;
                    win_done   <= 1'b1;
                    state      <= S_IDLE;
                end else begin
                    store_ridx <= scan_idx;
                    state      <= S_WIN_DEC;
                end
            end

            S_WIN_DEC: begin
                // 窗口预算已尽：不再产生任何（零额）付款，正常结束
                if (win_left == 24'd0) begin
                    pay_valid  <= 1'b0;
                    win_active <= 1'b0;
                    win_done   <= 1'b1;
                    state      <= S_IDLE;
                end else if (rd_payable) begin
                    begin : pay_pick
                        reg [23:0] p;
                        p = (rd_outst > win_left) ? win_left : rd_outst;
                        work_pay   <= p;
                        work_idx   <= scan_idx;
                        work_rec   <= store_rrec;
                        pay_token  <= `EDU_TOK(store_rrec);
                        pay_amount <= p;
                        pay_school <= `EDU_SCHOOL(store_rrec);
                        pay_valid  <= 1'b1;
                    end
                    state <= S_WIN_WAIT;
                end else begin
                    scan_idx <= scan_idx + 1'b1;
                    state    <= S_WIN_SCAN;
                end
            end

            S_WIN_WAIT: begin
                if (pay_grant) begin
                    // 握手即落盘：已付部分持久化，恢复后 outstanding=0，绝不重复支付
                    store_wrec <= work_rec;
                    `EDU_WORD(store_wrec, `EDU_W_PAID) <=
                        {8'd0, `EDU_PAID(work_rec) + work_pay};
                    if (`EDU_PAID(work_rec) + work_pay >=
                        `EDU_APPR(work_rec))
                        `EDU_WORD(store_wrec, `EDU_W_STATUS) <= {29'd0, `EDU_ST_PAID};
                    else
                        `EDU_WORD(store_wrec, `EDU_W_STATUS) <= {29'd0, `EDU_ST_PARTIAL};
                    store_widx <= work_idx;
                    store_we   <= 1'b1;
                    win_left   <= win_left - work_pay;
                    win_spent  <= win_spent + work_pay;
                    state      <= S_WIN_COMMIT;
                end
            end

            S_WIN_COMMIT: begin
                pay_valid <= 1'b0;
                scan_idx  <= scan_idx + 1'b1;
                state     <= S_WIN_SCAN;
            end

            // ================================= 查询：同步扫描 8 槽
            S_QUERY: begin
                if (q_cnt == `EDU_DEPTH) begin
                    q_prev_paid   <= sum_prev;
                    q_appr_unpaid <= sum_appr;
                    q_recon       <= sum_recon;
                    q_eligible    <= term_exists && (used_cnt < `EDU_DEPTH);
                    q_ready       <= 1'b1;
                    state         <= S_IDLE;
                end else begin
                    // store_ridx 在上一拍已指向 q_cnt，本拍读口稳定
                    if (`EDU_FAM(store_rrec) == q_family) begin
                        if (`EDU_TERM(store_rrec) == prev_term)
                            sum_prev <= sum_prev +
                                `EDU_PAID(store_rrec);
                        if (`EDU_TERM(store_rrec) == cur_term &&
                            (rd_status == `EDU_ST_APPROVED || rd_status == `EDU_ST_PARTIAL))
                            sum_appr <= sum_appr + rd_appr - rd_paid;
                        if (rd_status == `EDU_ST_RECON || rd_status == `EDU_ST_RECON_D)
                            sum_recon <= sum_recon +
                                `EDU_DIFF(store_rrec);
                    end
                    store_ridx <= (q_cnt + 4'd1);
                    q_cnt      <= q_cnt + 4'd1;
                end
            end

            default: state <= S_IDLE;
            endcase
        end
    end
endmodule
