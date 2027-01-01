---
name: codex-fleet
description: 把一个需求拆成多个子任务，分给受信任局域网里的其他电脑（子机器）上的 Codex 同时做，Claude 审查后由你汇总合并。用户说"分给其他电脑做""多机/多台电脑一起做""用 fleet 做""派给子机器"，需要多机协作运行 ComfyUI、剪切、转码、图片批处理，或要把某个项目文件夹初始化成可以分配任务的项目时使用。只在主控电脑上用。
---

# codex-fleet：多电脑协同

工具目录（下文称 KIT）：`{{KIT}}`
详细规则在 `KIT\AGENTS.md`，**开始前先完整读一遍**；本文件只说明怎么在任何项目里一句话启动它。所有 fleet 命令都在 KIT 目录下执行：

```
powershell -NoProfile -ExecutionPolicy Bypass -File "KIT\fleet.ps1" <命令> [参数]
```

更新工具时先看《子机自动更新说明.md》。在主控电脑的本地源码 `程序` 目录运行 `.\publish.ps1 -Destination <共享目录>` 完成同步和签名，保留 NAS 上的工位配置、密钥、任务和共享操作。已接入的工位随 IP 上报自动取包，正常升级无需重复手动部署。按 _nodes 中的 update.version、state 和 checkedUtc 区分已发布、待更新和已安装。单独连通 SSH 端口不能证明更新成功。

用户用自然语言要求多台电脑协作使用本地软件时，先读 KIT 目录的《软件自动适配说明.md》。用 fleet.ps1 health 更新一次工位状态，核对 _queue\stations.snapshot 和 _adapters。优先用专用任务类型和已验证操作。其他独立输入按软件与格式分组，每个输入建立单独的 type=adapt 项，沿用共享记录的 engine、goal、ext，默认 allowAI=false、assist=false。明确允许消耗额度时才开启首次 AI 适配。需 AI 试做的应用另外征得用户同意，不自动安装软件、传递账号或操作桌面。整批只调用一次 wait，结束后核对所有回执、产物和失败项。软件被发现不代表支持后台操作。

ComfyUI 工作流、视频剪切、转码、图片批处理和已登记的本地程序，先读 KIT 目录的《本地软件协作说明.md》。分别用 type=comfy、cut、transcode、image、tool 建立独立任务。用 fleet run 下发，一次 fleet wait 等待整批结束。纯本地任务无需 Git 和模型审查。核对每项状态和 outputs 中的全部文件，待核实时只重连原任务，避免重复消耗。

只需要对已有 .aep 出视频时，读 KIT 下的《工程队列使用说明.md》，按合成或队列项写 type=ae 任务，用 fleet run 下发。跳过 Git 初始化和模型审查。不同工程、镜头或独立交付项分别列队，不要把工位编号写进任务指令。

## 第 1 步　为 Codex 项目改动准备 Git 仓库

纯 AE 渲染、ComfyUI、剪切、转码、图片和其他本地软件任务直接进入第 2 步，按前面的对应类型派工，不初始化 Git。

用户说的项目文件夹记为 PROJECT（没说就用当前工作目录，并向用户确认）。运行：

```
powershell -NoProfile -ExecutionPolicy Bypass -File "KIT\skill\codex-fleet\scripts\init-project.ps1" -Path "PROJECT" -Kit "KIT" -Activate
```

它会：不是 Git 仓库就初始化、加 `.gitignore`（视频/音频/PSD/AE/3D 源文件/压缩包等大文件不进 Git）、做第一次提交、把 PROJECT 设为当前项目（写入 `fleet.config.json` 的 `projectRepo`）。按输出处理：

| 输出 | 你要做的 |
|---|---|
| `INIT` / `COMMIT` / `IGNORED` / `ACTIVE` | 正常，告诉用户一句即可 |
| `BIG 文件 (N MB)` | 问用户这些大文件任务要不要用；不用就加进 `.gitignore`，再运行一次 |
| `STOP` | 第一次提交被大文件挡住了，同上处理 |
| `DIRTY N 个未提交文件` | 子机器只收到最后一次提交的内容。**问用户**是否提交，同意后加 `-Commit` 再运行 |
| `ERROR` | 按提示处理，告诉用户 |

注意：被 `.gitignore` 排除的文件**不会发给子机器**。如果任务就是要改图片/视频等文件，跟用户说明，把需要的那几个文件从 `.gitignore` 里放出来（单个文件不要超过 50 MB）。

## 第 2 步：看哪些电脑能用

```
fleet probe
```
`ssh` 只表示探测到 SSH 服务。核对 `fleet.config.json` 的启用开关，用 `fleet check` 验证登录和工具。在主控检查版本或实际派工时，运行 `KIT\逐机检查更新和派工（主控）.bat`。它会单独核对每台工位身份、版本和缩图回传。跳过或缺少回报的工位不能算通过。审查机离线导致的 SKIPPED 需要单独说明。

## 第 3 步：拆分、下发、跟踪、汇总

本地软件任务按对应指南下发，结束后逐项核对回执和返回文件。以下步骤用于需要 Git 分支和审查的 Codex 项目改动。
1. 读项目，拆成**改动文件互不重叠**的子任务，写入 `KIT\tasks.json`（每个任务写清楚只许改哪些文件；用户提了审美、文案等审查要求就写进 `review` 字段）。
2. **把任务清单给用户确认**后再执行 `fleet run -Tasks tasks.json`。
3. 用工程队列查看进度，或用一次 `fleet wait -RunId <RunId>` 等待完成信号，避免高频模型轮询。状态到 done 或 error 后，用 `fleet status -RunId <RunId>` 逐项核实，任何一项失败或缺交付都要列明。
4. 读每个任务的 `result.md`、`review.md`，在集成分支 `fleet/<RunId>/merged` 里合并 PASS 的结果，写 `FINAL_REPORT.md`，把要点告诉用户。

**未经用户明确同意，不要合并到 main/master，也不要 push。** 使用来自受信任来源的项目，先确认仓库所有权和共享目录的写权限。

## 常见问题

- 用户问哪些电脑正在工作时，先读「工程队列」里的在执行任务和最新上报时间，再用 `fleet status -RunId <批次号>` 核对。`fleet probe` 无法显示工位正在执行哪个任务。
- 电脑连不上、新增电脑、停用电脑：见 `KIT\AGENTS.md` 第三、四部分；也可以让用户打开 `KIT\打开管理面板.bat` 操作。
- 沙箱拦了 ssh/scp：仅申请本次派工所需的访问权限。
