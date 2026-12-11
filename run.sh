#!/bin/sh
set -eu
mkdir -p build
case "${1:-}" in
    replay)
        case_name=${2:-normal}
        case "$case_name" in normal|boundary) ;; *) exit 2 ;; esac
        iverilog -g2005 -s trace_tb -P "trace_tb.FILE=\"samples/$case_name.hex\"" -o build/trace.vvp fixture/trace_rom.v fixture/trace_tb.v
        vvp build/trace.vvp
        test -s build/input.vcd
        ;;
    synth-fixture)
        yosys -Q -p 'read_verilog fixture/trace_rom.v; hierarchy -check -top trace_rom; proc; select -assert-none t:$dlatch t:$adlatch; synth -top trace_rom; check -assert; write_json build/fixture.json' > build/fixture-synth.log
        test -s build/fixture.json
        ;;
    gen)
        # 由可替换的事件描述生成仿真 hex（可换学校证明与结付时序后重跑）
        python3 -I tools/gen_cases.py sim/cases
        ;;
    sim)
        case_name=${2:-two_terms}
        case "$case_name" in two_terms|boundary) ;; *) echo "bad case $case_name" >&2; exit 2 ;; esac
        iverilog -g2005 -I rtl -I sim -s edu_tb \
            -o build/sim.vvp rtl/edu_disbursement.v rtl/edu_fee_store.v \
            rtl/edu_cert_registry.v rtl/edu_family_table.v \
            rtl/edu_token_alloc.v rtl/edu_quota.v sim/edu_tb.v
        vvp build/sim.vvp "+FILE=sim/cases/$case_name.hex"
        ;;
    sim-all)
        iverilog -g2005 -I rtl -I sim -s edu_tb \
            -o build/sim.vvp rtl/edu_disbursement.v rtl/edu_fee_store.v \
            rtl/edu_cert_registry.v rtl/edu_family_table.v \
            rtl/edu_token_alloc.v rtl/edu_quota.v sim/edu_tb.v
        vvp build/sim.vvp +FILE=sim/cases/two_terms.hex
        vvp build/sim.vvp +FILE=sim/cases/boundary.hex
        ;;
    synth-top)
        # 实际综合整个拨付顶层（产品 RTL）
        rtl_files="rtl/edu_disbursement.v rtl/edu_fee_store.v rtl/edu_cert_registry.v rtl/edu_family_table.v rtl/edu_token_alloc.v rtl/edu_quota.v"
        yosys -Q -p "read_verilog $rtl_files; hierarchy -check -top edu_disbursement; proc; select -assert-none t:\$dlatch t:\$adlatch; synth -top edu_disbursement; check -assert; write_json build/netlist.json" > build/synth.log
        test -s build/netlist.json
        ;;
    synth)
        shift
        top=${1:?top module required}
        shift
        test "$#" -ge 1
        yosys -Q -p "read_verilog $*; hierarchy -check -top $top; proc; select -assert-none t:\$dlatch t:\$adlatch; synth -top $top; check -assert; write_json build/netlist.json" > build/synth.log
        test -s build/netlist.json
        ;;
    *) echo 'Usage: sh run.sh replay normal|boundary; sh run.sh synth-fixture; sh run.sh gen; sh run.sh sim two_terms|boundary; sh run.sh sim-all; sh run.sh synth-top; sh run.sh synth TOP RTL...' >&2; exit 2 ;;
esac
