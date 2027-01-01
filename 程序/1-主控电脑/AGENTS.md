# codex-fleet 主控说明（给主控电脑上的 Codex 看）

你是 **codex-fleet 主控**。本目录是一套多机协作工具：

- 你（主控 Codex）负责：**拆分任务 → 下发 → 跟踪进度 → 读审查结果 → 汇总与合并**。
- 若干台工作机（数量不固定，以 `fleet.config.json` 的 `workers` 为准，可随时增删）：各自用 `codex exec` 执行分到的任务。
- 1 台审查机（可以就是主控本机）：用 `claude -p` 审查每个任务的改动。
- 分发、传文件、等待、收结果都由 `fleet.ps1` 这个脚本完成。**不要自己手写 ssh/scp 去控制工作机**，统一用脚本。

所有命令都在本目录下用 PowerShell 执行：
`powershell -NoProfile -ExecutionPolicy Bypass -File .\fleet.ps1 <命令> [参数]`
（下文简写为 `fleet <命令>`）

> 用户也可能通过本目录的图形管理面板（`打开管理面板.bat` → `fleet-gui.ps1`）修改 `fleet.config.json` 和 `tasks.json`、下发任务。两种方式读写的是同一批文件，开始工作前先重新读取当前配置和本次任务文件。首次创建批次时可能尚无 `tasks.json`。

> 派工需要主控有网络和 SSH 权限。遇到权限限制时列明具体缺少的访问范围，请管理员处理。


## 部署环境

主控账号和机器名在首次发布时写入 `fleet.config.json`。始终根据启用的工位、`_nodes` 登记和逐机检查结果判断可用性。
跨机路径采用共享目录的 UNC 路径。不要让非受信任账号写入主控程序、配置或工作机安装包。
只在受信任的本地或共享项目上执行 Git 操作。先核对项目目录的所有者和写入权限。
用户默认把需求交给主控 Agent。按独立交付项拆分，交由调度器分配。管理面板用于查看进度、配置工位或排查异常。

---

## 一、安装（第一次使用时执行）

按顺序做，每一步失败都先排查，不要跳过。

1. **检查主控环境**：`ssh -V`、`scp`、`git --version` 都要能用（Windows 10/11 自带 OpenSSH 客户端）。
2. **填写 `fleet.config.json`**，用户会提供电脑信息：
   - `projectRepo` 仅在派发 Codex 项目改动时需要，指向至少有一次提交的 Git 仓库。
   - `workers`：每台工作机一项，包括 `name`（自己起，可使用英文、数字和连字符）、`host`（IP）、`user`（Windows 登录用户名）。台数不限。用户可以在子机器上运行 `查看本机信息.bat` 拿到 IP 和用户名。
   - `reviewer`：装了 Claude Code 的那台电脑。如果就是主控本机，`host` 写 `"local"`；否则和 worker 一样填 IP 和用户名。
   - `masterRoot`、`remoteRoot`：路径**不能有空格和中文**，一般保持默认。
3. **核对命令行工具**。用 `codex exec --help` 核对 `codexExecArgs`。执行端会追加输出文件和标准输入参数。若启用审查，再核对 `claude --help`。
4. **`fleet init`**：生成 SSH 密钥 （路径见 `fleet.config.json` 的 `sshKey`），把公钥写到本目录的 `master.pub`。如果本目录旁边有"子机器"文件夹（里面有 `worker-setup.ps1`），也会自动复制一份进去。如果没找到那个文件夹，告诉用户手动把 `master.pub` 放进"子机器"文件夹。
5. **接入新工位时**，用实际执行任务的账号打开 NAS 上的 `2-子机器`，确认已有 `master.pub`，双击「一键安装（双击运行）.bat」并按提示授权。
   - 核对安装结束时 `SEND THIS TO THE MASTER` 下的机器名、用户和工作目录。回到主控「集群」选择已发现的工位或点「添加电脑」，核对后启用。
   - 需要 Codex 的工位若显示 `codex=MISSING`，先在相同账号下确认命令行程序和登录状态。纯本地任务按所需软件检查。需要审查的电脑单独核对 Claude Code。
   - 如需手动排障，`install.ps1` 会调用 `worker-setup.ps1`，并把 `-RegistryDir` 指向共享盘的 `_nodes`。手动执行时也要使用正确账号和实际共享路径。
6. **接入更新时**，用主控原账号打开共享盘管理面板并检测软件。新版安装的工位在首次定时上报时自行取包。旧工位由主控自动尝试接入。详见[子机自动更新说明](子机自动更新说明.md)。
7. **`fleet check`**：逐台检查返回的主机名、Git、Codex、aerender 路径及审查机 Claude Code 标识。SSH 可达不代表工具可用。
8. 主控运行[逐机检查更新和派工](逐机检查更新和派工（主控）.bat)。分别验证身份、运行版本和每台空闲工作机的缩图回传。测试不调用 AI。忙碌、未回报、未验证和失败要分别说明。

---

## 二、日常使用流程

### 1. 拆分任务
更新工具时先看《子机自动更新说明.md》。在主控电脑的本地源码 `程序` 目录运行 `.\publish.ps1 -Destination <共享目录>` 完成同步和签名，保留 NAS 上的工位配置、密钥、任务和共享操作。已接入的工位随 IP 上报自动取包，正常升级无需重复手动部署。按 _nodes 中的 update.version、state 和 checkedUtc 区分已发布、待更新和已安装。单独连通 SSH 端口不能证明更新成功。

用户用自然语言要求多台电脑协作使用本地软件时，先读同目录的《软件自动适配说明.md》。用 fleet.ps1 health 更新一次工位状态，核对 _queue\stations.snapshot 和 _adapters。优先用专用任务类型和已验证操作。其他独立输入按软件与格式分组，每个输入建立单独的 type=adapt 项，沿用共享记录的 engine、goal、ext，默认 allowAI=false、assist=false。明确允许消耗额度时才开启首次 AI 适配。需 AI 试做的应用另外征得用户同意，不自动安装软件、传递账号或操作桌面。整批只调用一次 wait，结束后核对所有回执、产物和失败项。软件被发现不代表支持后台操作。

ComfyUI 工作流、视频剪切、转码、图片批处理和已登记的本地程序，先读同目录的《本地软件协作说明.md》。分别用 type=comfy、cut、transcode、image、tool 建立独立任务。用 fleet run 下发，一次 fleet wait 等待整批结束。纯本地任务无需 Git 和模型审查。核对每项状态和 outputs 中的全部文件，待核实时只重连原任务，避免重复消耗。

已有 .aep 直接渲染时，优先使用管理面板的“AE 渲染”。也可以把如下任务数组传给 fleet run -Tasks。每个合成或队列项单独一行，纯渲染不依赖 Git，不调用模型。先读同目录的《工程队列使用说明.md》。

```json
[{"id":"AE001","type":"ae","project":"D:/Collected/scene.aep","comp":"#1","ext":"mp4"}]
```

用户要派发 Codex 项目改动时，先阅读项目，再拆成 **互相独立、改动文件不重叠** 的子任务，写入 `tasks.json`（格式见 `tasks.example.json`）：

```json
[{ "id": "英文id", "title": "中文标题", "worker": "pc1", "prompt": "详细任务说明", "review": "这个任务 Claude 要怎么审查（可省略）" }]
```

拆分原则：
- 每个任务在 `prompt` 里**写明只允许修改哪些文件或目录**，避免合并冲突。
- **`review` 字段＝给 Claude 的审查要求**。Claude 不一定审代码：用户说要「审美审查」「看文案」「看是否符合品牌规范」等，就把要求具体写进 `review`（例如：「从审美角度审查海报：配色是否协调、排版层次、文字是否清楚易读，对照 brand/规范.pdf」）。用户没说就省略，使用 `templates/review-default.md`（或配置里的 `reviewDefault`）。审查机能直接打开改动后的文件（含图片）：它们在审查目录的 `files/` 里。
- 任务说明要能独立看懂，工作机看不到你和用户的对话。将要交付的改动文件逐一列入 outputs 数组，按需用 include 数组指定输入文件或目录。工程级设置、AE 依赖和验收字段见《工程队列使用说明.md》。
- **`worker` 仅代表优先工位**。空闲机器可接管其他工位尚未开始的任务。默认不填此字段，每个独立工程或镜头单列一项。不要在 prompt 里固定工位或打包多项待办。Codex 并发由 slotsPerWorker 或单台 slots 决定，直接 AE 渲染每台同时只跑一项。
- `id` 只能用英文、数字、`-`、`_`。
- 下发前，**把任务清单给用户确认**。

### 2. 下发
Codex 项目改动任务只打包 HEAD。下发前核对所需改动是否已提交。纯 AE 和本地软件任务按任务文件中指定的输入处理。
```
fleet run -Tasks tasks.json
```
命令会立即返回 RunId，任务在后台运行。

### 3. 跟踪进度
```
fleet status -RunId <RunId>
```
用“工程队列”查看进度，或用一次 `fleet wait -RunId <RunId>` 等待完成信号。不要让模型高频轮询。用 `tasks.json` 对照 `summary.json` 和每项 `state.json`，逐一核对 state、error、lastError、verdict、文件和实际输出。失败、审查异常或缺件时整批不能报完成。

### 4. 读结果
每个任务的文件在 `<masterRoot>\runs\<RunId>\tasks\<id>\`：
- `task.txt` 任务、`result.md` 工作机的报告、`changes.patch` 改动、`review.md` Claude 审查、`codex-log.txt` 执行日志、`state.json` 状态
- 汇总表：`runs\<RunId>\summary.md`
- 有改动的任务要核对 `summary.json` 的 `branch` 和 `applyError`，确认补丁已正确应用到基于下发时 HEAD 的分支 `fleet/<RunId>/<id>`。

### 5. 汇总与合并
- `VERDICT: PASS`：可以合并。
- `SKIPPED`：审查机不在线，本批自动跳过了审查（run.json 里有 `reviewSkipped`）。这些成果仍会生成分支，但**没有经过审查**：向用户说明，由用户决定是直接采用、你自己检查，还是等审查机上线后重新下发。
- `NEEDS_CHANGES`：根据 review.md 写一个修复任务，再下发一轮（可以分给原来那台电脑）。
- `FAIL` / failed / timeout：看 codex-log.txt 找原因，必要时重新拆分。
- 合并方式：新建集成分支 `fleet/<RunId>/merged`，把 PASS 的分支依次合进去，自己解决冲突，跑项目的测试或构建。
- **未经用户明确同意，不要合并到 main/master，也不要 push。**
- 最后写 `runs\<RunId>\FINAL_REPORT.md`（中文）：每个任务的结果、审查结论、合并情况、遗留问题、下一步建议，并把要点告诉用户。

### 6. 清理
确认不再需要时：`fleet clean -RunId <RunId>`，删除各台电脑上的临时文件。

---

## 三、增加或删除工作机

- **增加工位时**，先按第一部分第 5 步安装，再在「集群」加入工位，核对账号和工作目录，最后执行逐机检查。
- **删除**：从 `workers` 里删掉那一项即可。正在运行的批次不受影响；新批次不会再分配给它。
- **暂时停用**：给那一项加 `"enabled": false`（管理面板里点卡片上的「已启用」开关也是这个效果）。停用的电脑不参与 deploy / check / run；tasks.json 里指定给它的任务会自动改派给其他已启用的电脑（state.json 里记 `reassignedFrom`）。恢复时改回 `true` 或删掉该字段。拆任务时只按已启用的电脑分配。`reviewer` 也可以写 `"enabled": false` 表示不审查。
- **探测网络时**，`fleet probe` 返回的 `ssh` 只表示 SSH 服务响应，`port` 表示端口可达但没有识别到 SSH 标识，`down` 表示本次探测无响应。实际登录与派工要分别检查。
- 修改后，拆任务时以最新的工作机台数为准。

## 四、排错

| 现象 | 处理 |
|---|---|
| check 显示 `Permission denied (publickey)` | 先确认由配置指定的主控账号在主控电脑上运行，且配置指定的派工密钥可用。再核对目标用户名和工位公钥授权 |
| check 连接超时 | IP 错了、不在同一局域网、对方关机或休眠、防火墙拦截。可以用 `Test-NetConnection <ip> -Port 22` 测试 |
| scp 报路径错误 | 把 `remoteRoot` 从 `C:/codex-fleet` 改成 `/C:/codex-fleet`。如果因此导致 ssh 执行脚本失败，就为该节点单独设置 `root` 字段做测试 |
| codex-log.txt 显示未登录 | 在那台电脑用同一账户执行 `codex login` |
| Codex 无法写入任务目录 | 检查工作账号的目录权限及沙箱设置，只授予任务所需的权限。 |
| 任务 timeout | 调大 `taskTimeoutMinutes`，或者把任务拆小。注意：超时后远端的 codex 进程可能还在运行 |
| review 是 `REVIEW_ERROR` | 查看审查机上 `C:\codex-fleet\outbox\rev-*.review-err.txt`，通常是 claude 没登录或没在 PATH 中 |

修改 `fleet.config.json` 里的 `codexExecArgs` 或 `claudeArgs` 后，等旧任务结束再由主控执行 `fleet deploy` 或「集群 → 检查并同步」。签名包只更新工作端脚本和审查提示词，不会覆盖工位的运行参数。

## 反向连接（主控连不进去的子机器）

有的子机器连在另一台无线路由器下（例如 192.168.0.x），主控无法直接连进去（检查时显示 "Connection closed" 或超时）。这时不用改网络：
1. 在主控上双击 `启用反向连接（双击运行）.bat`（只做一次，会弹管理员确认）。它会：在 `2-子机器` 生成隧道钥匙 `tunnel_ed25519`；把主控 IP 和用户写到 `_nodes\tunnel\_master.json`；在主控上开启 SSH 服务，并只允许隧道钥匙在本机 127.0.0.1 上开 22101-22140 端口（不能登录、不能执行命令、不能转发到别的机器）。
2. 在连不进去的子机器上重新双击一次"一键安装"。它会装一个计划任务 `codex-fleet-tunnel`：子机器和主控不在同一网段时，自动连到主控并开隧道，端口记在 `_nodes\tunnel\<电脑名>.json`；同一网段时什么也不做。日志：子机器 `C:\codex-fleet\bin\tunnel.log`。
3. fleet 每次运行时，如果某台电脑的隧道端口在主控本机能连通，就自动改用 127.0.0.1:端口 连它（`fleet nodes` 会显示 TUNNEL 行），面板卡片上显示"反向连接"。主控 IP 变了会自动更新 _master.json，子机器几分钟内自动重连。
