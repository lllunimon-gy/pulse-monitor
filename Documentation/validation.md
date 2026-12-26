# 验证范围与证据

CI 在 macOS 上执行 Swift Package 单元/边界/实际 RunLoop 测试，运行 Python 回归工具测试，
构建 iOS Simulator 示例，再安装启动并保存截图。模拟器检查用于编译、启动和布局，
不代表真机性能、低内存或能耗验收完成。

运行检查固定在 macOS 15 / Xcode 16.4；另一任务在 macos-latest 编译包与 Release 示例，
同时覆盖可复现的运行基线和最新 SDK。自动卡顿实验在 scene 进入 active 后触发，
在模拟器内核对原始事件，公开产物包含截图、实验状态与数字摘要。功能分支通过 PR 验证，避免 push/PR 重复启动模拟器。

## 本机复现

在装有 iPhone 模拟器运行时的 Mac 上，从仓库根目录执行。脚本创建一台专用模拟器，检查应用身份、图标、应用与包的隐私清单，依次完成普通启动、等待实验与上次会话复查，最后移除这台临时设备。输出放在本地 `artifacts/` 下。CI 使用托管机器上的预置模拟器。

```sh
swift test --enable-code-coverage
python3 Tools/check_readme.py
python3 -m unittest discover -s Tools -p 'test_*.py'
xcodebuild -project Examples/PulseExample.xcodeproj -scheme PulseExample \
  -configuration Debug -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath DerivedData CODE_SIGNING_ALLOWED=NO build
python3 Tools/simulator_smoke.py
```

## 一次可追溯的运行

[728df4b 的 PR 检查](https://github.com/lllunimon-gy/pulse-monitor/actions/runs/51911259678) 完成 39 项 Swift 测试、5 项 Python 回归工具测试与两套 SDK 构建。首次正常启动后结束进程，第二次启动触发 600 ms 主线程等待，检查恢复事件和原始轨迹。第三次启动按上一次会话筛选，独立复算计数、P95、最大值并检查 JSON 字段白名单。

当次[摘要](summary-example.json)包含 3 条符合条件的恢复事件，最长约 608.74 ms。模拟器自身亦可能产生其他卡顿，不能把所有记录归因于 sleep。测试要求至少一条带 main-sleep 轨迹的恢复事件，不固定事件总数，也不把这个小样本当作业务 P95。

## 自动化覆盖

- 阈值、去重、恢复 ID、空闲与生命周期。
- 采样间已经结束的区间、多区间历史、结束时间精度、发现轨迹保留、惰性现场采集。
- 有界交付、慢消费者的恢复容量、合并/丢弃统计、停止后的排队失效。
- 旧档案兼容、批量 upsert、字节上限、损坏保留、失败重试、诊断包往返。
- Span 父子关系/容量/幂等结束，CPU 多核心差分和重置。
- 可变刷新预算、后台间隔重置、帧窗口容量。
- 弱观察不持有对象，会话 unknown，MetricKit 规范化去重与容量。
- 回归工具拒绝设备/单位不匹配、Debug、不足五次、非有限值。

## 尚需真机验证

| 场景 | 状态 | 所需原始证据 |
|---|---|---|
| 关闭/开启监控的开销 | 未执行 | Release、固定设备，至少五次 Instruments traces |
| ProMotion / 低电量刷新变化 | 未执行 | Animation Hitches 与 callback cadence 对照 |
| 文件保护、锁屏、后台挂起 | 未执行 | 生命周期日志与文件读写结果 |
| 低内存/低存储 | 未执行 | 系统诊断、失败路径与应用行为 |
| 系统 MetricKit 实际交付 | 未执行 | 设备原始载荷与接收时间 |
| 多窗口/嵌套 RunLoop | 未完成系统验证 | 专用宿主、输入脚本与探针日志 |

不附虚构的 CPU、内存改善百分比或“零开销”结论。CI 不能替代上述设备实验。
