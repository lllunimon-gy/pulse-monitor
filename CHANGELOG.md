# Changelog

## 0.3.0

- 按会话、事件阶段和时长筛选，按 ID 保留恢复边界，独立统计缺失边界的记录。
- 分享改为 EventSummary 字段白名单，DiagnosticBundle 继续供本地使用。
- 减少限额归档的重复编码，写盘期间允许记录新事件。取消每秒轮询 MetricKit 原始档案。
- 在额外一次模拟器重启后核对上一会话的真实恢复事件和统计结果。

## 0.2.0

- RunLoop probe retains 64 qualifying completed intervals and reports observed end boundaries.
- Hang events preserve initial breadcrumbs/context; recovery enriches spans/resources.
- Bounded per-ID delivery coalesces updates, reserves terminal capacity and exposes loss counters.
- Added business spans/signposts, process CPU/memory sampling, frame-cadence windows and weak lifetime observations.
- Added previous-session evidence with unknown exit attribution and version-tolerant MetricKit raw archives.
- Added byte/age-bounded batch persistence, legacy archive decoding and versioned diagnostic export.
- Expanded the example into an interactive experiment lab with before/after scheduling controls.
- Added regression comparison tooling, boundary tests and simulator launch/persistence smoke checks.
- Migration: HangPhase adds cancelled; callbacks may skip detected and deliver a complete recovered event.
  MetricKit receive callbacks now run on a private background queue.

## 0.1.0

- Initial RunLoop hang monitor, breadcrumbs, bounded event archive, MetricKit adapter and example.
