# Pulse

[![CI](https://github.com/lllunimon-gy/pulse-monitor/actions/workflows/ci.yml/badge.svg?branch=feat%2Fdiagnostics-lab)](https://github.com/lllunimon-gy/pulse-monitor/actions/workflows/ci.yml)　**gy** · Swift 5.9+ / Objective-C · iOS 15+ / macOS 12+ · MIT

主线程计算和等待都能制造 600 ms 的停顿。把两次实验放到事件时间线里，哪一次消耗了 CPU，哪一次在等锁，哪些只能靠 Instruments 确认？

<img src="Documentation/timeline.png" width="310" alt="Pulse 示例的 iOS 模拟器运行截图">

## 运行

在 Mac 上克隆仓库，用 Xcode 打开 [示例工程](Examples/PulseExample.xcodeproj)，选择 iPhone 模拟器运行。示例直接依赖仓库根目录的 Swift Package。已有工程可以在 Xcode 的 Add Package Dependencies 中选择本地目录，勾选 `Pulse` 产品。要固定版本，可使用仓库 URL 和经过验证的提交号。

```sh
git clone -b feat/diagnostics-lab https://github.com/lllunimon-gy/pulse-monitor.git
cd pulse-monitor
swift test
open Examples/PulseExample.xcodeproj
```

示例在“实验、事件、资源”三个页面之间切换。先点主线程等待，再看事件的起止边界。切换“仅本次会话”、状态和最短时长，分享按钮会导出当前筛选结果的[数字摘要](Documentation/summary-example.json)。标签、设备信息、绝对时间和 MetricKit 原文保留在本机。

## 接入

```swift
import Pulse

let breadcrumbs = BreadcrumbBuffer(capacity: 64)
let recorder = EvidenceRecorder()
let batch = EventBatch(capacity: 100)
let monitor = HangMonitor(breadcrumbs: breadcrumbs, evidence: recorder) { event in
    batch.record(event)
}
// 在主线程持有并启动 monitor，生命周期结束时调用 stop()
monitor.start()
breadcrumbs.record(category: "navigation", message: "open-detail")
```

[接入指南](Documentation/integration.md) 提供后台批量持久化、采集生命周期和版本变化。事件可能直接以 recovered 交付，同一 ID 应更新原记录。示例每秒刷新数值，系统诊断档案只在启动和内容变化时读取。

## 如何解读一条记录

| 想知道的事 | 先看哪里 | 还需要什么 |
|---|---|---|
| 忙了多久 | RunLoop 区间、事件状态和结束边界 | 有边界的恢复项才参与 P95。只有观测上界时查看原记录。 |
| 忙在哪 | 页面、冻结轨迹、父子 Span 和 signpost | 与 [Apple 卡顿分析](https://developer.apple.com/documentation/xcode/understanding-hangs-in-your-app) 对照，重叠时间本身无法证明因果。 |
| 是否伴随资源压力 | CPU 差分、物理内存、热状态、帧间隔、弱对象观察 | 低频采样可能漏峰值，DisplayLink 间隔不能代替 GPU 与 Hitch 数据。 |
| 上次为何中断 | 会话检查点与内存警告 | 未显式结束的会话保留 unknown。另查 [MetricKit](https://developer.apple.com/documentation/metrickit) 和系统诊断。 |
| 有哪些漏报 | 探针、投递、缓冲、Span 的丢弃计数 | 慢消费者会造成合并和丢弃。进程被结束时尚未落盘的记录可能丢失。 |

## 动手顺序

1. 运行主线程 CPU 计算与 sleep，记录事件时长和 CPU 差分，随后用 Time Profiler 对照。
2. 试锁等待、MainActor 短任务、图片解码和列表更新。每次只切一个开关。
3. 触发慢消费者，观察 2 个投递槽位下的合并和丢弃。切到后台再回来，查看取消状态。
4. 结束并重开示例，核对本次与历史会话。对比摘要和详情，解释为什么有些时长没进入 P95。

实验会故意造成短暂卡顿。详细现场请使用静态、非敏感标签。采样可能受嵌套 RunLoop、调试器暂停和调度饥饿影响。这里没有通用崩溃捕获、任意线程取栈或自动上传。

[设计](Documentation/design.md) · [动手实验](Documentation/experiments.md) · [验证记录](Documentation/validation.md) · [变更记录](CHANGELOG.md) · [参与开发](CONTRIBUTING.md)
