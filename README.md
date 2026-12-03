# apple-tools

读写 macOS **日历 / 提醒事项 / 备忘录** 的命令行工具，为 Agent 调用而设计。

- 日历、提醒事项走 **EventKit**
- 备忘录走 **Apple Events**（Notes 没有公开 API），通过统一的 JXA 接入层调用
- 输出默认 JSON，错误结构化，退出码稳定，非交互
- 日期只接受绝对时间（`2026-12-03 10:00`），相对时间由调用方先算好；时长用 `1h30m`

---

## 安装

```bash
git clone <repo> && cd apple-tools
make release          # 编译 + hardened 签名 + entitlements → dist/apple-tools
./scripts/install.sh  # 安装到 ~/.local/bin（可用 PREFIX=/usr/local/bin）
```

要求：macOS 14+、Xcode 15+（在 macOS 26.6 / Swift 6.3 上验证）。

---

## 权限：为什么需要 disclaim

macOS 的 TCC 按**责任进程（responsible process）**归因，不是按二进制签名。一个普通 CLI 会继承宿主的额度：

| 宿主 | 非 disclaim 进程读到 |
|---|---|
| Agent 宿主（Claude Desktop 等） | `writeOnly`，请求直接 `granted=false`，不弹窗 |
| 已授权的 Terminal | `fullAccess` |

EventKit 只会给**拥有独立身份的进程**弹授权框。所以本项目对所有 EventKit 命令做了自重启：用 `responsibility_spawnattrs_setdisclaim` 把子进程标记为独立 TCC 主体，再由它发起请求。

```
events / reminders / calendars            → 会 disclaim
permissions / doctor                      → 会 disclaim
permissions / doctor --notes              → 不 disclaim（Notes 走 Automation，授权跟客户端身份）
notes / schema / help                     → 不 disclaim
```

### 首次授权

```bash
apple-tools permissions request          # 日历 + 提醒事项，弹两个框，点「允许」
apple-tools permissions request --notes  # 备忘录的 Automation 授权
```

授权按**可执行文件路径**记录：在同一路径上重新编译（签名身份不变）不需要再授权；但把二进制**复制到新路径**（例如安装到 `~/.local/bin`）会被 macOS 视为新的主体，需要就地再授权一次。若怀疑记录错位：

```bash
./scripts/register-app.sh                     # 注册最小 .app，让 tccutil 认得这个 identifier
apple-tools permissions reset                 # tccutil reset + 重新请求
```

---

## 命令速查

输出默认跟随终端：管道/重定向时是 JSON，TTY 下是表格。用 `--format json|table|plain` 强制。

### 日历

```bash
apple-tools calendars list
apple-tools events list --from 2026-12-03 --to 2026-12-10
apple-tools events create --title "周会" --start "2026-12-04 10:00" --duration 30m --alarm-before 10m
apple-tools events get <event-id>
apple-tools events update <event-id> --start "2026-12-04 11:00" --duration 45m
apple-tools events delete <event-id> --yes
```

重复事件默认只改本次（`--span this`），改整个系列用 `--span future`。

### 提醒事项

```bash
apple-tools reminders lists
apple-tools reminders list --status incomplete --due-before 2026-12-10
apple-tools reminders create --title "交电费" --due 2026-12-04          # 仅日期 → 全天
apple-tools reminders create --title "打电话" --due "2026-12-04 18:00"  # 带时刻 → 定时
apple-tools reminders update <id> --clear-due
apple-tools reminders complete <reminder-id>
apple-tools reminders complete <reminder-id> --undo
apple-tools reminders delete <reminder-id> --yes
```

### 备忘录

```bash
apple-tools notes folders
apple-tools notes list --limit 20
apple-tools notes get <note-id> --body-format plain
apple-tools notes create --title "会议纪要" --body $'第一段\n\n第二段'
apple-tools notes update <note-id> --append-body "补充一句"
apple-tools notes search "关键词"
apple-tools notes delete <note-id> --yes
```

写操作默认拒绝执行，需要 `--yes`；加 `--dry-run` 可以只看计划、不落盘。

### 诊断

```bash
apple-tools doctor              # 环境、签名、EventKit 状态（disclaimed 子进程内读取）
apple-tools permissions status
apple-tools schema              # 完整机读契约（命令、字段、退出码）
```

---

## 给 Agent 的契约

### 成功

```json
{
  "ok": true,
  "command": "events.list",
  "data": [ ... ],
  "meta": { "count": 3, "truncated": false, "schemaVersion": 1 }
}
```

### 失败（写到 **stderr**，同时返回非零退出码）

```json
{
  "ok": false,
  "command": "events.create",
  "error": {
    "code": "PERMISSION_DENIED",
    "message": "Calendar access was not granted.",
    "hint": "Run `apple-tools permissions request`, ...",
    "details": { "entity": "calendar", "status": "denied" }
  }
}
```

请按 `error.code` 分支，不要匹配 `message`。

### 退出码

| code | 含义 |
|---|---|
| 0 | 成功 |
| 1 | 运行时错误 |
| 2 | 参数错误（含日期解析失败） |
| 3 | 权限被拒 |
| 4 | 资源不存在 |
| 5 | 需要确认（破坏性操作缺 `--yes`） |
| 6 | 名称有歧义（`details.candidates` 给出候选） |
| 64 | 命令行语法错误（未知子命令/选项、缺少必填参数；由参数解析器直接输出） |

disclaim 子进程的退出码会原样透传。

### 日期（只接受绝对时间）

不做相对时间。`today` / `tomorrow` / `+90m` 这类输入要求工具在运行时确定基准，结果依赖命令执行的时刻，既不可复现，也容易和调用方的意图错位。需要相对时间时，请**先自己算成绝对时间**再传入（例如 `date -v+1d +%Y-%m-%d`）。

只接受下面这些形式，且必须**整串匹配**：

```
2026-12-03T10:00:00+08:00    ISO 8601，带偏移时必须带秒
2026-12-03T10:00             本地时间（可省略秒）
2026-12-03 10:00[:SS]        本地时间
2026-12-03                   仅日期
```

时间单位 `s/m/h/d/w` **只用于时长**，即 `--duration` 与 `--alarm-before/--alarm-after`：

```
30m / 1h30m / 2d             --duration
15m / 2h                     --alarm-before / --alarm-after
```

会被**拒绝**而不是被"纠正"：

```
today / tomorrow / yesterday / now   相对词
+90m / -1d / today+2h                相对偏移
2026/12/03                           未定义的分隔符
10:00                                只有时刻，缺日期
2026-1-3                             未补零
2026-12-03 10:00 tomorrow            末尾有多余内容
2026-12-03T10:00+08:00               带偏移但缺秒
```

语义上同样不猜：

- 事件 `--start` / `--end` 写成纯日期（`2026-12-03`）却没加 `--all-day` → 报错，提示补时间或加 `--all-day`。
- `--all-day` 配上带时刻的值（`--start "2026-12-03 10:00"`）→ 报错，不会静默截断到零点。
- `--all-day` 与 `--duration` 同时出现 → 报错。
- `events list --from/--to` 与提醒 `--due` 接受纯日期：前者是区间边界（`--to` 取当天结束），后者的纯日期即"全天"。`--from` 不传时由 CLI 取当天零点（这是默认值，不是对输入的解析）。

输出一律 `2026-12-03T10:00:00+08:00`（带偏移），全天项目输出 `2026-12-03`。

### 稳定 ID

| 对象 | 字段 | 来源 |
|---|---|---|
| 事件 | `id` | `EKEvent.eventIdentifier` |
| 提醒 | `id` | `EKReminder.calendarItemIdentifier` |
| 日历 / 列表 | `id` | `EKCalendar.calendarIdentifier` |
| 笔记 | `id` / `url` | `x-coredata://...` + `applenotes:note/<id>` 深链 |
| 笔记文件夹 | `id` | `x-coredata://...` |

`--calendar` / `--list` 接受 id 或名称；重名会返回 `AMBIGUOUS` 并列出候选。

---

## 限制

- 全天事件的 `end` 输出为**包含的最后一天**，与 `events create --all-day --end` 的输入语义对称。
- `responsibility_spawnattrs_setdisclaim` 是私有 SPI。若未来失效，程序会打印警告并退回宿主额度，EventKit 命令随之报 `PERMISSION_DENIED`。
- 首次 EventKit 调用需要一次性的人工授权点击；`--dry-run` 不会触发授权。
- **备忘录删除是移到「最近删除」**，不会真正销毁。默认 `notes list` / `notes search` 会隐藏该文件夹，`--include-deleted` 可以看到；`notes get` 对被删笔记仍能读取，`folder.title` 会显示 `Recently Deleted`。回收站靠名称识别，名单覆盖 macOS 自带的 27 种语言写法，外加 `trash` / `bin` / `papierkorb` 等通用别名。
- **备忘录正文是 HTML**。CLI 用纯文本接口：`--body` 按空行分段转成 `<div>`，标题作为首行；`--body-format html` 可读原始标记。
- `notes update --body` 是**整篇替换**，只想追加请用 `--append-body`。
- `notes search` 需要读取正文，默认最多扫描 2000 条；达到上限时 `meta.truncated` 为 `true`。
- Notes 走 Automation，授权归**调用方宿主**；换个宿主运行需要它自己授权一次（`doctor --notes` 可查看）。

---

## 排错

| 现象 | 处理 |
|---|---|
| `PERMISSION_DENIED`（日历/提醒） | `apple-tools permissions request`，看 `doctor` 的 `disclaimed` 字段 |
| `PERMISSION_DENIED`（备忘录） | 授权属于**发起命令的宿主**，不是 apple-tools。到 系统设置 → 隐私与安全性 → 自动化，勾选该宿主（Terminal、Agent 宿主等）的「备忘录」；或在该宿主里执行 `apple-tools permissions request --notes` 触发授权框 |
| 弹窗不出现 | 确认从有 UI 的会话启动；`doctor` 应显示 `disclaimed: true` |
| 重编译后权限失效 | 检查签名身份是否变了（`doctor` 的 `signature`） |
| 记录错位 | `./scripts/register-app.sh` + `apple-tools permissions reset` |

---

## 项目结构

```
Sources/
  AppleToolsKit/
    Support/              错误码、输出信封、日期解析、表格渲染
    Model/                DTO
    Scripting/            统一 JXA 接入：运行器、前置脚本、调用器、错误映射
    Calendar/             EventKit 日历
    Reminders/            EventKit 提醒
    Notes/                Notes 的 JXA 脚本与 HTML 组合
    Permissions/          EventKit 权限 + responsibility disclaim
  AppleToolsCLI/
    Commands/             各子命令
    Support/              全局选项 + ToolCommand 协议
Resources/Info.plist      TCC usage description，链接进二进制
scripts/build.sh          编译 + hardened 签名 + entitlements
scripts/register-app.sh   生成最小 .app 并注册（供 tccutil 使用）
Tests/                    单元测试
```

## 接入新的脚本类 App（JXA）

所有 Apple Events 能力共用一套接入层。新增一个 App 只需要写脚本和 DTO，不用再处理进程启动、参数传递、超时与错误码。

```
Sources/AppleToolsKit/Scripting/
  ScriptRunner.swift      启动 osascript；argv 传参；超时；stdout/stderr 同时排空
  ScriptPrelude.swift     共享 JS 前置（safe / ms / parseOptions / bulk / rgbHex）
  ScriptCaller.swift      options → JSON argv，解码回复，识别 {"error": ...}
  ScriptError.swift       错误 token → ToolError 的统一映射表
  AutomationProbe.swift   “这个进程能否驱动该 App”的通用探测
```

新增一个 App 的步骤：

1. `Sources/AppleToolsKit/<App>/<App>Scripts.swift` —— 用 `ScriptProgram.build(helpers:body:)` 写程序：
   - 输入从 `argv[0]` 的 JSON 取（`parseOptions`）
   - 输出 `JSON.stringify(...)`
   - 失败返回 `{ "error": "<CODE>", "message": "..." }`
2. `Sources/AppleToolsKit/<App>/<App>Service.swift` —— 持有 `ScriptCaller`，把回复映射成 DTO。
3. 若引入新的错误 token，在 `ScriptErrorMap.rules` 加一条；未知 token 会落到通用 `AUTOMATION_FAILED`，并保留 token 名便于排查。
4. CLI 层加命令；如果该 App 的授权应归调用方宿主（Automation 类），确认 `Responsibility.needsDisclaim` 对该子命令返回 `false`。

约定：

- 用户数据只经 `argv` 传递，**绝不拼进脚本源码**。
- 程序自包含（前置 + helpers + body），`--debug-script` 打印的就是实际执行的脚本。
- 回复一律是单个 JSON 文档：列表用数组，详情用对象，错误用 `{error}`。
