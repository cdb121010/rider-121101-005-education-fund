`timescale 1ns/1ps
// 教育基金拨付控制自检测试台：
//  从 64 位事件 ROM 重放可替换的来件，自动握手并对每项预期做断言；
//  内置断电（rst_n 拉低、por_n 保持）与付款通道受阻模型；
//  同一份 RTL 可换学校证明与结付时序（不同 hex）重跑。
module edu_tb;
    parameter FILE_DEF = "sim/cases/two_terms.hex";
    reg [8*128-1:0] FILE;
    parameter FAMILY    = 8'd7;
    parameter [23:0] DEFAULT_WIN = 24'd1000;
    parameter ROM_DEPTH = 128;

    `include "sim_defs.vh"

    reg clk = 1'b0;
    always #5 clk = ~clk;

    // DUT 信号
    reg         rst_n = 1'b0;
    reg         por_n = 1'b0;

    reg         cfg_valid = 1'b0;
    reg  [23:0] cfg_year_limit=0, cfg_term_limit=0, cfg_window_budget=DEFAULT_WIN;

    reg  [1:0]  sch_kind=0; reg sch_valid=0;
    reg  [7:0]  sch_family=FAMILY, sch_child=0, sch_item=0, sch_school=0;
    reg  [7:0]  sch_year=0, sch_term=0;
    reg  [23:0] sch_amount=0, sch_token=0;
    reg  [1:0]  sch_rcpt_kind=0;
    wire        sch_ready;
    wire        err_badtoken, err_duplicate, err_nocert, err_stale, err_full, err_rel;

    reg         rel_valid=0; reg [7:0] rel_family=FAMILY, rel_child=0, rel_generation=0;
    reg         rel_op=0;
    wire        rel_ready, rel_err_frozen, rel_err_full;

    reg         term_valid=0; reg [7:0] term_id=0;
    reg         appr_valid=0; reg [7:0] appr_child=0, appr_item=0;
    wire        appr_ready, appr_deferred; wire [23:0] appr_token;

    reg         win_valid=0; reg [23:0] win_budget=0;
    wire        win_done; wire [23:0] win_spent;

    wire        pay_valid; wire [23:0] pay_token, pay_amount; wire [7:0] pay_school;
    reg         pay_grant=0;

    reg         q_valid=0; reg [7:0] q_family=FAMILY;
    wire        q_ready; wire [23:0] q_prev_paid, q_appr_unpaid, q_recon;
    wire        q_eligible;

    // 监控锁存
    reg [23:0] last_appr_token=0; reg last_deferred=0;
    reg [23:0] last_pay_amount=0, last_pay_token=0; reg pay_seen=0;
    reg [23:0] last_win_spent=0;
    reg        err_stale_q=0, err_nocert_q=0, err_dup_q=0, err_badtok_q=0;
    reg        err_rel_q=0, err_frozen_q=0, rel_ready_q=0, vch_ok_q=0;

    integer errors = 0;
    integer checks = 0;

    edu_disbursement #(.TOKEN_BASE(24'd100), .FAMILY_ID(FAMILY)) dut (
        .clk(clk), .rst_n(rst_n), .por_n(por_n),
        .cfg_valid(cfg_valid), .cfg_year_limit(cfg_year_limit),
        .cfg_term_limit(cfg_term_limit), .cfg_window_budget(cfg_window_budget),
        .sch_kind(sch_kind), .sch_valid(sch_valid),
        .sch_family(sch_family), .sch_child(sch_child), .sch_item(sch_item),
        .sch_school(sch_school), .sch_year(sch_year), .sch_term(sch_term),
        .sch_amount(sch_amount), .sch_token(sch_token),
        .sch_rcpt_kind(sch_rcpt_kind),
        .sch_ready(sch_ready),
        .err_badtoken(err_badtoken), .err_duplicate(err_duplicate),
        .err_nocert(err_nocert), .err_stale(err_stale),
        .err_full(err_full), .err_rel(err_rel),
        .rel_valid(rel_valid), .rel_family(rel_family), .rel_child(rel_child),
        .rel_generation(rel_generation), .rel_op(rel_op),
        .rel_ready(rel_ready), .rel_err_frozen(rel_err_frozen),
        .rel_err_full(rel_err_full),
        .term_valid(term_valid), .term_id(term_id),
        .appr_valid(appr_valid), .appr_child(appr_child), .appr_item(appr_item),
        .appr_ready(appr_ready), .appr_deferred(appr_deferred),
        .appr_token(appr_token),
        .win_valid(win_valid), .win_budget(win_budget),
        .win_done(win_done), .win_spent(win_spent),
        .pay_valid(pay_valid), .pay_token(pay_token), .pay_amount(pay_amount),
        .pay_school(pay_school), .pay_grant(pay_grant),
        .q_valid(q_valid), .q_family(q_family),
        .q_ready(q_ready), .q_prev_paid(q_prev_paid),
        .q_appr_unpaid(q_appr_unpaid), .q_recon(q_recon),
        .q_eligible(q_eligible)
    );

    // 事件 ROM
    reg [63:0] rom [0:ROM_DEPTH-1];
    integer ri;

    // 事件暂存
    reg [7:0]  cur_year = 8'd1;
    reg [7:0]  cur_term_id = 8'd1;
    reg [23:0] pend_amt = 24'd0;
    reg [7:0]  pend_school = 8'd1;
    integer grant_block = 0;   // >0 时暂不握手

    initial begin
        if ($test$plusargs("DUMP")) begin
            $dumpfile("build/sim.vcd");
            $dumpvars(0, edu_tb);
        end
        for (ri=0; ri<ROM_DEPTH; ri=ri+1) rom[ri] = 64'd0;
        FILE = FILE_DEF;
        if (!$value$plusargs("FILE=%s", FILE)) FILE = FILE_DEF;
        $readmemh(FILE, rom);
        // 记录尺寸断言
        if ((`EDU_REC_BYTES * `EDU_DEPTH) > 512) begin
            $display("FATAL record footprint %0d exceeds 512 bytes",
                     `EDU_REC_BYTES * `EDU_DEPTH);
            $finish_and_return(2);
        end
        power_on();
        run_all();
        $display("---------------------------------------------");
        if (checks == 0) begin
            $display("FATAL no checks executed (empty/missing ROM?)");
            $finish_and_return(2);
        end
        $display("CASE %s : checks=%0d errors=%0d", FILE, checks, errors);
        if (errors != 0) $finish_and_return(1);
        $display("SELF-CHECK PASSED");
        $finish;
    end

    // 全局看门狗，防止驱动死锁
    initial begin
        wait (rst_n === 1'b1);
        #500000;
        $display("FATAL watchdog timeout @%0t state=%0d", $time, dut.state);
        $finish_and_return(3);
    end

    task power_on;
        begin
            por_n = 1'b0; rst_n = 1'b0; pay_grant = 1'b0;
            repeat (4) @(posedge clk);
            por_n = 1'b1;
            @(posedge clk);
            rst_n = 1'b1;
            repeat (2) @(posedge clk);
        end
    endtask

    task power_cycle;
        input integer hold;
        begin
            @(posedge clk);
            rst_n = 1'b0;
            pay_grant = 1'b0;
            repeat (hold) @(posedge clk);
            rst_n = 1'b1;
            repeat (2) @(posedge clk);
        end
    endtask

    task tick;
        input integer n;
        integer t;
        begin for (t=0;t<n;t=t+1) @(posedge clk); end
    endtask

    // 监控：捕获脉冲
    always @(posedge clk) begin
        if (pay_valid) begin
            last_pay_amount <= pay_amount;
            last_pay_token  <= pay_token;
            pay_seen        <= 1'b1;
        end
        if (win_done) last_win_spent <= win_spent;
        err_stale_q  <= err_stale  ? 1'b1 : err_stale_q;
        err_nocert_q <= err_nocert ? 1'b1 : err_nocert_q;
        err_dup_q    <= err_duplicate ? 1'b1 : err_dup_q;
        err_badtok_q <= err_badtoken ? 1'b1 : err_badtok_q;
        err_rel_q    <= err_rel    ? 1'b1 : err_rel_q;
        err_frozen_q <= rel_err_frozen ? 1'b1 : err_frozen_q;
        rel_ready_q  <= rel_ready  ? 1'b1 : rel_ready_q;
    end

    // 付款通道：对每次 pay_valid 上升沿只回一个单周期 grant 脉冲
    reg pay_valid_d = 1'b0;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            pay_grant   <= 1'b0;
            pay_valid_d <= 1'b0;
        end else begin
            pay_valid_d <= pay_valid;
            if (pay_valid && !pay_valid_d) begin
                // 新付款请求的首个周期：受阻则等待，否则单脉冲握手
                if (grant_block > 0) pay_grant <= 1'b0;
                else                 pay_grant <= 1'b1;
            end else if (pay_valid && pay_grant && grant_block == 0) begin
                pay_grant <= 1'b0;   // 握手仅维持一拍
            end else if (pay_valid && grant_block > 0) begin
                grant_block <= grant_block - 1;
                if (grant_block == 1) pay_grant <= 1'b1;
            end else begin
                pay_grant <= 1'b0;
            end
            if ($test$plusargs("DBG") && pay_valid)
                $display("DBG grant pv=%b pvd=%b grant=%b block=%0d state=%0d",
                         pay_valid,pay_valid_d,pay_grant,grant_block,dut.state);
        end
    end

    // 等待学校接口握手
    task wait_sch;
        integer guard;
        begin
            guard = 0;
            while (!sch_ready && guard < 50) begin
                @(posedge clk); guard = guard + 1;
            end
            if (guard >= 50) begin
                $display("FAIL timeout waiting sch_ready"); errors = errors + 1;
            end
            @(posedge clk);
            sch_valid <= 1'b0;
            tick(2);
        end
    endtask

    task do_config;
        input [23:0] yl; input [23:0] tl;
        begin
            @(posedge clk);
            cfg_valid <= 1'b1; cfg_year_limit <= yl; cfg_term_limit <= tl;
            @(posedge clk); cfg_valid <= 1'b0;
            tick(2);
        end
    endtask

    task do_cert;
        input [7:0] school; input [7:0] termx; input [7:0] yearx;
        begin
            @(posedge clk);
            sch_kind <= `EDU_KIND_CERT; sch_valid <= 1'b1;
            sch_family <= FAMILY; sch_school <= school;
            sch_year <= yearx; sch_term <= termx;
            wait_sch;
            if ($test$plusargs("DBG"))
                $display("DBG cert school=%0d term=%0d year=%0d ready=%b dup=%b full=%b cur=%0d prev=%0d",
                         school,termx,yearx,sch_ready,err_duplicate,err_full,dut.cur_term,dut.prev_term);
        end
    endtask

    task do_rel;
        input [7:0] child; input [7:0] genx; input op;
        begin
            @(posedge clk);
            rel_valid <= 1'b1; rel_family <= FAMILY; rel_child <= child;
            rel_generation <= genx; rel_op <= op;
            @(posedge clk);
            while (!rel_ready && !rel_err_frozen && !rel_err_full) @(posedge clk);
            @(posedge clk); rel_valid <= 1'b0; tick(2);
        end
    endtask

    task do_vch;
        input [7:0] child; input [7:0] item;
        input [23:0] amt; input [7:0] school;
        begin
            @(posedge clk);
            sch_kind <= `EDU_KIND_VCH; sch_valid <= 1'b1;
            sch_family <= FAMILY; sch_child <= child; sch_item <= item;
            sch_school <= school; sch_year <= cur_year; sch_term <= cur_term_id;
            sch_amount <= amt;
            vch_ok_q <= 1'b0;
            wait_sch;
            vch_ok_q <= sch_ready && !err_nocert && !err_duplicate &&
                        !err_stale && !err_full && !err_rel;
            if ($test$plusargs("DBG"))
                $display("DBG vch child=%0d item=%0d ready=%b nocert=%b dup=%b stale=%b full=%b rel=%b certmatch=%b famex=%b hitkey=%b",
                         child,item,sch_ready,err_nocert,err_duplicate,err_stale,err_full,err_rel,
                         dut.u_cert.q_match, dut.u_fam.q_exists, dut.hit_key);
        end
    endtask

    task do_approve;
        input [7:0] child; input [7:0] item;
        begin
            @(posedge clk);
            appr_valid <= 1'b1; appr_child <= child; appr_item <= item;
            @(posedge clk);
            while (!appr_ready) @(posedge clk);
            // 当拍输出已稳定，立即阻塞采样，避免与监控寄存器竞争
            last_appr_token = appr_token;
            last_deferred   = appr_deferred;
            if ($test$plusargs("DBG"))
                $display("DBG appr child=%0d item=%0d deferred=%b tok=%0d chkok=%b wrap=%b st=%0d",
                         child,item,appr_deferred,appr_token,dut.chk_ok,dut.tok_wrap,
                         dut.store_rrec[`EDU_W_STATUS*32 +: 3]);
            @(posedge clk); appr_valid <= 1'b0; tick(2);
        end
    endtask

    task do_revoke;
        input [23:0] token;
        begin
            @(posedge clk);
            sch_kind <= `EDU_KIND_REV; sch_valid <= 1'b1; sch_token <= token;
            wait_sch;
        end
    endtask

    task do_rcpt;
        input [23:0] token; input [23:0] amt; input finalx;
        begin
            @(posedge clk);
            sch_kind <= `EDU_KIND_RCPT; sch_valid <= 1'b1;
            sch_token <= token; sch_amount <= amt;
            sch_rcpt_kind <= finalx ? `EDU_RCPT_FINAL : `EDU_RCPT_PART;
            wait_sch;
        end
    endtask

    task do_term;
        input [7:0] newterm; input [7:0] newyear;
        begin
            @(posedge clk);
            term_valid <= 1'b1; term_id <= newterm;
            @(posedge clk); term_valid <= 1'b0; tick(2);
            cur_term_id <= newterm;
            if (newyear != 8'd0) cur_year <= newyear;
            if ($test$plusargs("DBG"))
                $display("DBG term new=%0d year=%0d dut_cur=%0d term_valid=%b rst=%b",
                         newterm,newyear,dut.cur_term,term_valid,rst_n);
        end
    endtask

    task do_window;
        input [23:0] budget;
        integer guard;
        begin
            @(posedge clk);
            win_valid <= 1'b1; win_budget <= budget;
            @(posedge clk); win_valid <= 1'b0;
            guard = 0;
            while (!win_done && guard < 60) begin
                @(posedge clk); guard = guard + 1;
                if ($test$plusargs("DBG"))
                    $display("DBG win st=%0d scan=%0d ridx=%0d rdst=%0d rdpay=%b left=%0d active=%b",
                             dut.state, dut.scan_idx, dut.store_ridx,
                             dut.rd_status, dut.rd_payable, dut.win_left, dut.win_active);
            end
            if (guard >= 60) $display("FAIL window guard timeout");
            @(posedge clk); tick(2);
        end
    endtask

    task do_query;
        input [7:0] fam;
        begin
            @(posedge clk);
            q_valid <= 1'b1; q_family <= fam;
            @(posedge clk);
            while (!q_ready) @(posedge clk);
            @(posedge clk); q_valid <= 1'b0; tick(2);
        end
    endtask

    task do_check;
        input [15:0] sel; input [23:0] expect;
        reg [23:0] actual;
        reg ok;
        begin
            checks = checks + 1;
            actual = 24'd0; ok = 1'b1;
            case (sel)
                `CHK_PREV_PAID:   actual = q_prev_paid;
                `CHK_APPR_UNPAID: actual = q_appr_unpaid;
                `CHK_RECON:       actual = q_recon;
                `CHK_ELIGIBLE:    actual = {23'd0, q_eligible};
                `CHK_APPROVE_TOK: actual = last_appr_token;
                `CHK_DEFERRED:    actual = {23'd0, last_deferred};
                `CHK_ERR_STALE:   actual = {23'd0, err_stale_q};
                `CHK_ERR_NOCERT:  actual = {23'd0, err_nocert_q};
                `CHK_ERR_DUP:     actual = {23'd0, err_dup_q};
                `CHK_ERR_BADTOK:  actual = {23'd0, err_badtok_q};
                `CHK_ERR_REL:     actual = {23'd0, err_rel_q};
                `CHK_ERR_FROZEN:  actual = {23'd0, err_frozen_q};
                `CHK_REL_READY:   actual = {23'd0, rel_ready_q};
                `CHK_PAY_LAST:    actual = last_pay_amount;
                `CHK_PAY_TOK:     actual = last_pay_token;
                `CHK_WIN_SPENT:   actual = last_win_spent;
                `CHK_USED_SLOTS:  actual = {20'd0, dut.u_store.used_cnt};
                `CHK_YEAR_USED:   actual = dut.u_quota.year_used;
                `CHK_TERM_USED:   actual = dut.u_quota.term_used;
                `CHK_VCH_ACCEPT:  actual = {23'd0, vch_ok_q};
                default: ok = 1'b0;
            endcase
            if (!ok || actual !== expect) begin
                $display("FAIL check=%0d expect=%0d actual=%0d @%0t", sel, expect, actual, $time);
                errors = errors + 1;
            end else begin
                $display("ok   check=%0d =%0d", sel, actual);
            end
            // 边沿类错误检查后清锁存
            err_stale_q=1'b0; err_nocert_q=1'b0; err_dup_q=1'b0;
            err_badtok_q=1'b0; err_rel_q=1'b0; err_frozen_q=1'b0;
            rel_ready_q=1'b0;
        end
    endtask

    // 事件分发
    task run_all;
        integer n; reg [63:0] w;
        reg [7:0] typ; reg [15:0] aa, bb; reg [7:0] dl;
        begin
            n = 0;
            while (n < ROM_DEPTH) begin
                w = rom[n];
                dl = w[63:56]; typ = w[47:40]; aa = w[39:24]; bb = w[23:8];
                if (dl != 0) tick(dl);
                if ($test$plusargs("DBG"))
                    $display("DBG ev n=%0d type=%0d A=%0d B=%0d", n, typ, aa, bb);
                case (typ)
                    `EV_EMPTY:   n = ROM_DEPTH;
                    `EV_CONFIG:  do_config(aa, bb);
                    `EV_CERT:    do_cert(aa, bb, cur_year);
                    `EV_REL:     begin
                        if (bb[7]) do_rel(aa, bb[6:0], `EDU_REL_DEL);
                        else       do_rel(aa, bb[6:0], `EDU_REL_ADD);
                    end
                    `EV_SETAMT:  begin pend_amt = aa; pend_school = bb[7:0]; end
                    `EV_VCH:     do_vch(aa, bb, pend_amt, pend_school);
                    `EV_APPROVE: do_approve(aa, bb);
                    `EV_RCPT:    do_rcpt(aa, bb[14:0], bb[15]);
                    `EV_REVOKE:  do_revoke(aa);
                    `EV_TERM:    do_term(aa, bb);
                    `EV_WINDOW:  do_window(aa);
                    `EV_QUERY:   do_query(aa);
                    `EV_POWER:   power_cycle(aa);
                    `EV_NOGRANT: grant_block = aa;
                    `EV_GRANT:   grant_block = 0;
                    `EV_CHECK:   do_check(aa, bb);
                    default: begin
                        $display("FAIL unknown event type=%0d", typ);
                        errors = errors + 1;
                    end
                endcase
                n = n + 1;
            end
        end
    endtask
endmodule
