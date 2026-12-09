# Agent Note: 永久删除的批量并行原生路径

Status: implemented

## Problem

`CapsLock + Shift + D` 删除大量文件时逐个经 AutoHotkey 调用 POSIX unlink。500 个 4 KiB 文件在 NTFS 上约需 420 至 600 ms；每次删除都经过 AHK 解释器与 DllCall，目录递归也只能逐个尝试删除后再判断是否为空。

## Decision

新增 `Native/FileDeleter.c` 编译的 `FileDeleter-x64.dll` / `FileDeleter-x86.dll`，由 AHK 通过 `LoadLibraryExW` 加载并调用 `CapsDeleteBatch`。对文件夹或至少 64 个选择项，原生代码批量枚举目录树，收集普通文件与 reparse point（不跟随），用最多 4 个线程同步执行 `NtSetInformationFile(FileDispositionInformationEx)` 的 POSIX unlink；全部线程结束后由深到浅删除目录并检查结果，返回前所有删除均已完成。

不足 64 项的普通文件保持 AHK 路径；单个目录也交给原生代码。原生库不存在、加载失败或报告失败时，保留现有 AHK POSIX、Win32 及 Shell 回退。Junction 与符号链接只删除链接本身；只读属性由 disposition 标志忽略；共享打开的条目仍立即释放路径名。`scripts/build_file_deleter.ps1` 用 Zig 交叉编译两种架构，CI 与发布流程显式构建。

## Alternatives considered

- 纯 AutoHotkey 并行不可行：AHK 线程不能并行执行 DllCall，且解释器开销本身就是每文件成本之一。
- `NtDeleteFile` 基准中位数约 495 ms，略快于 POSIX 的 502 ms，但共享打开时只保留删除挂起状态、不立即释放路径名，破坏现有语义，故不采用。
- Win32 `DeleteFileW`、overlapped 句柄与批量目录枚举均无稳定数量级收益；批量枚举中位数约 597 ms，未优于现有递归。
- 把删除移到后台并提前返回看似极快，但并非实际删除完成，不能作为加速。

## Consequences

收益有限：30 轮交替基准（500 个 4 KiB 文件、25 个目录、E: NTFS）配对中位节省约 76 ms，26/30 轮更快，约 16%；距离 100 倍（约 4 ms）差距很大。剩余时间主要在 NTFS 与过滤驱动的逐文件删除，无法仅靠更换 API 消除。

构建和分发增加一个原生 DLL：`lib/` 是构建产物并被忽略，发布时由 Ahk2Exe 将对应架构的 DLL 作为内嵌资源打进 exe，运行时释放到程序目录。缺少 DLL 时功能仍可用，只是退回较慢路径。

## Testing

- `scripts/FileDeleterSmoke.ahk`：当前标签页解析、歧义拒绝、锁定失败、共享打开后立即复用路径、只读、嵌套目录、目录内 junction 目标保留，以及 80 文件批量的完成、共享打开和失败重试；`CAPSLOCK_DELETE_NO_NATIVE=1` 覆盖无原生库回退。
- x64 与 x86 的 AHK 烟测及 `scripts/HotkeyRegression.ahk` 回归。
- NTFS 基准在计时窗口内校验所有文件与目录实际消失，交替运行现有实现与原生实现，报告中位数、最小/最大值与配对差值。
