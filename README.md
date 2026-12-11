# 子女教育基金的学期凭证与分段拨付

用于新型就业形态服务权益终端的数字硬件工程。

`protocol.md` 说明接口信息和合成来件。`samples` 中的输入为本地合成事件，可替换为其他号码、时序及有效范围。环境需 Icarus Verilog 11.0、Yosys 0.23 和 POSIX shell。

运行 `sh run.sh replay normal` 或 `sh run.sh replay boundary` 可重放来件并查看 `build/input.vcd`。`sh run.sh synth-fixture` 仅综合非产品输入 ROM，以检查工具入口。

产品 RTL 完成后可用 `sh run.sh synth <顶层模块名> <Verilog 源文件列表>` 检查层级、意外锁存器和综合网表。此入口不会替代产品功能验证。

## 产品 RTL：学期资格与分段拨付

`rtl/` 为可综合的拨付控制（顶层 `edu_disbursement`），设计细节见 `docs/design.md`。
费用项记录每条 48 字节，双学期八项合计 384 字节（≤512）。数据面走 `por_n` 上电复位、
断电保持；控制面走 `rst_n` 工作复位，付款握手落盘后断电恢复续发且不重复支付。

- `sh run.sh gen`：由 `tools/gen_cases.py` 生成可替换的学校证明/结付时序事件
- `sh run.sh sim two_terms` 或 `sh run.sh sim boundary`：跑单组自检测试
- `sh run.sh sim-all`：跑完全部断言（两学期紧邻不串账、额度暂缓、分次窗口、
  未付/迟到撤销、断电续付、超额回执差额等）
- `sh run.sh synth-top`：实际综合整个拨付顶层，断言无锁存器、检查零问题

