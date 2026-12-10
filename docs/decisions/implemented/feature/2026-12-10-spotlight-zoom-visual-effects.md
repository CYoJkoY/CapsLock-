# Agent Note: 聚光灯与动态放大的共存、清晰度与收放动效

Status: implemented

## Problem

聚光灯与动态放大各自覆盖全屏，此前互相排斥：启动一个会停止另一个。用户反馈放大后的文字模糊，需要验证放大像素是否保持原始颜色。聚光灯只有瞬时开关，没有过渡，用户要求加入收放动效，并把默认快捷键改为 `CapsLock + G`。

## Decision

聚光灯默认快捷键改为 `CapsLock + G`。快捷键配置升级为 `version=2`；旧格式中已保存的 `spotlight=o`、`zoom=z` 原样保留，只有它们与其它绑定冲突时才丢弃并回退：聚光灯依次尝试新默认键、`o`、`+g`、`!g`、`^g`，放大依次尝试新默认键、`+z`、`!z`、`^z`。仍有冲突时继续尝试 Ctrl+Alt+F1 至 F24，以免整份配置回退；新格式与旧格式中显式保存的 `o`、`z` 都保持原样。

聚光灯与放大可以同时运行，不再互相停止。聚光灯窗口始终置于放大窗口之上，放大在 Magnification 模式下把自己的窗口加入 `MagSetWindowFilterList` 排除列表。

在 Windows 10 2004 及以上，放大改用整数倍像素复制：用 `SetWindowDisplayAffinity(WDA_EXCLUDEFROMCAPTURE)` 把自身窗口排除出捕获，再从 `GetDC(NULL)` 以 `StretchBlt`（COLORONCOLOR）绘制到 DIB 并 `UpdateLayeredWindow` 呈现。源矩形取整，故每个放大像素都是原像素的精确副本。旧系统仍走 Magnification API 回退。

聚光灯加入收放动效：开启时由全屏向内收拢到聚光区，关闭时由聚光区向外扩展到全屏，200 ms 的 smoothstep 过渡，中途反向时从当前进度继续。动效每帧只把缓存的羽化位图用 `StretchBlt` 缩放到临时 DIB，不逐像素重算；静止且无过渡时不重绘，屏幕区域与羽化位图复用。动效开关持久化于 `[Spotlight] animation`，默认开启；程序退出时跳过关闭动效。

`CapsLock + C` 纯文本复制成功后在光标旁的 ToolTip #8 位置显示 600 ms 的短提示，不抢焦点、不改变粘贴行为。

## Alternatives considered

- 继续互斥：实现简单，但用户无法在放大的同时聚光，违背两种效果可叠加的实际用法。
- 放大保留 Magnification API 缩放：由合成器完成、光标静止时不更新源矩形，但无法直接控制像素复制方式；新路径以每帧一次位块传输换取可验证的像素清晰度，静止光标下间隔至少 32 ms 刷新动态内容。
- 动效逐帧重算羽化梯度：视觉相同但 CPU 开销随面积增长；缩放缓存位图把每帧成本限定为一次缩放与一次分层呈现。
- 旧配置一律回退默认：会让用户已自定义的其他快捷键丢失；逐键迁移并避让冲突保留整份配置。

## Consequences

两种效果可叠加，放大在支持的系统上保持像素级清晰。动效增加一处 200 ms 的过渡状态机与临时 DIB，关闭动效即回到立即开关。捕获排除要求 Windows 10 2004 及以上；更旧系统保留原有 Magnification API 路径。像素测试依赖能把光标放到指定位置，受限或虚拟化会话会跳过该部分。GDI 回归验证重复开关不增长，并检查进程对象计数的增量上限；它未逐项识别 Windows/AHK 持有的对象。

## Testing

- [可视效果回归](../../../../scripts/VisualEffectsSmoke.ahk)：两种启动顺序的共存与独立关闭、窗口层级、整数倍放大像素颜色、静止时实时刷新、三种形状与软硬边缘的空闲复用、收起动画中途反向与终点、动画画面释放及 GDI 对象上限。
- [快捷键注册表回归](../../../../scripts/HotkeyRegistrySmoke.ahk)：默认键、旧配置保留与冲突回退、`version=2` 保留显式 `O`，以及真实按下 `G`/`Z` 时聚光灯与放大被派发并释放按键锁存。
- [快捷键引用回归](../../../../scripts/HotkeyRegression.ahk)：快捷键参考与实际绑定一致、语言表列数、配置读写对称。
- [CI](../../../../.github/workflows/test.yml)：AutoHotkey 语法校验及 x64/x86 无头回归。
