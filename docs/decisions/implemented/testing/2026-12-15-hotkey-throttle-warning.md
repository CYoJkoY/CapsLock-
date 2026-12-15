# Agent Note: 高频热键不再弹出节流确认

Status: implemented

## Problem

AutoHotkey 默认在 2 秒内收到超过 70 次热键时暂停派发并弹出继续确认。CapsLock Extended 的快速重复输入会触发该对话框，打断用户操作。

## Decision

脚本启动时设置 `A_HotkeyInterval := 0`，禁用该频率提示。保留 AutoHotkey 原有每间隔热键上限，因为它只控制提示条件，而不是限制热键派发。回归脚本将测试进程的 `A_MaxHotkeysPerInterval` 降为 1，让旧间隔设置只需两个快速事件就会触发节流，然后应用生产间隔设置并发送 400 次真实热键事件，断言所有回调完成；源码回归单独确保生产入口继续设置为 0。

## Alternatives considered

- 提高 `A_MaxHotkeysPerInterval`：任何固定阈值仍可能被更高频输入触发；该设置也不如直接关闭间隔提示准确表达要求。
- 只做源码断言：可以防止启动设置被误删，却不能证明 AutoHotkey 运行时不再打断热键。

## Consequences

热键不再因高频输入弹出此确认框。该设置不改变热键动作或键盘自动重复。400 次运行时测试将频率阈值降到 1，因而很快越过旧节流阈值；如果生产设置失效，AutoHotkey 会暂停派发，回调计数不足即失败。

## Testing

- [高频热键回归](../../../../scripts/HotkeyThrottleSmoke.ahk)：设置间隔为 0 后验证 400 次热键回调和无提示框。
- [源码回归](../../../../scripts/HotkeyRegression.ahk)：确保应用在启动前设置 `A_HotkeyInterval := 0`。
- [CI](../../../../.github/workflows/test.yml)：执行高频运行时回归。
