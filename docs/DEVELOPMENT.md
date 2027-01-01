# AgentPort 1.95b · 构建、测试与归档格式

所有命令在仓库根目录执行。日常使用请看[换机指南](GUIDE.md)。原始交付包的校验值见[版本索引](CHECKSUMS.md)。

1.95b：修正 ExFAT 空文件首次写入后 inode 变化导致的 D06 误报。写入后同步，以描述符固定对象，关闭写入句柄并从目标目录重新打开，逐字节比对并校验 SHA-256。取消和失败时只清理对应路径仍指向本次所开文件的副本。不修改归档格式。运行 `bash tests/exfat.sh` 在临时磁盘映像中测试；该脚本不会对物理移动盘执行写入。

1.95：进度条为独立固定轨道，文字和绘制分别刷新，不在 Model 发布每条进度。计时采用文件数和字节数拟合、预计完成时刻中值、限速修正和显示迟滞；试还原清理按已删除文件计数。外接卷先在本机生成并试还原 ZIP，以目录描述符无覆盖写入和回读，失败时提示本机副本位置。支持独占重命名时使用隐藏部分文件；不支持时以独占新建写入最终名字，异常断开可能留下不完整 ZIP。关闭浏览使用串行队列，正常退出等待清理结束。外接卷测试只在 TEST_FIXTURES 临时目录进行故障注入。

1.94：Delivery.swift 在发布前从已封装 ZIP 完整试还原到独立临时目录；浏览、试还原、覆盖还原分别使用独占短名 .ap-m-、.ap-t-、.ap-r-。Archive.swift 分开报告首帧和后续帧错误。Shelf.browse 在本机比对失败时自动尝试只读索引，并在只读计划中禁止写回。WorkBuddy.swift 处理备份内的 projects/<项目>/<ID>.jsonl；可选标题只读取备份中的普通 SQLite 快照，不操作客户端数据库。源码目录不要放入真实备份或账号数据。

使用说明见随包文档。Inventory.swift 只在后台读取白名单元数据；桌面清单限 1 MiB / 512 个直接依赖，任务 JSON 限 8 MiB，目录遍历限 25 万条、48 层。Engine.swift 在环境模式写入前后复查，Overview.inventory 只随认证密文保存。LocalGuard.swift 只核对授权标记元数据并绑定用户确认，拒绝向新环境注入本机凭证；PathRepair.swift 在另行确认后以 RENAME_SWAP 交换简单补丁和原件。EnvironmentUI.swift 提供只读预检、原机和本机对照、重新核对、授权说明和修复预览。所有测试仅用合成数据。

版本按 1.91、1.92、1.93 顺延。主窗口使用独立品牌侧栏，按真实系统按钮边界避让。MigrationArt.swift 的 Reel 将五个场景按轮洗牌，每段 4 秒，边界淡化 0.3 秒。应用和视频共用绘制函数。MotionView.swift 使用原生屏幕同步信号，目标刷新率 60 Hz 或更高；实际帧率取决于显示器、系统和负载。离屏绘制耗时与视频解码检查不代表前台持续帧率。

macOS 13+ 原生 SwiftUI 工具，静态链接随附的 BSD 许可 Zstandard 解码子集，无需另装依赖和网络服务。最终用户只需解压发布包。操作方法及限制见随包《使用说明》。

1.8 在 Chrome.swift 中测量 AppKit 标准按钮的边界，仅在窗口左上角和合并面板避让。Library.swift 只在指定目录逐个读取候选者的文件属性及至多 1100 字节的前缀，绝不根据未校验的摘要决定还原内容。LibraryUI.swift 负责挑选备份及合并来源。Delivery.swift 实现与应用分离的纯数据 ZIP，使用目录身份判断是否另存应用，逐文件验证相同副本后复用。Portable.swift 保持对 1.7 ZIP 的读取兼容，外层为限制性 STORE ZIP/ZIP64；内部为压缩加密 APORT。读取时重建中央目录和校验全包 CRC，向 0700 暂存目录只写一个固定名称的文件。外层 CRC 不证明来源可信，内层仍由 AES-GCM 认证。

## 本地构建和回归测试

在装有 Apple Command Line Tools、Swift 及 macOS SDK 的 Mac 上，在源码目录执行：

```bash
bash build.sh
bash tests/run.sh
bash tests/merge.sh
bash tests/portable.sh
bash tests/inventory.sh
bash tests/guard.sh
bash tests/repair.sh
for suite in scope transcript extract plugin shelf; do bash tests/$suite.sh; done
bash tests/views.sh
bash tests/movie.sh
bash tests/timing.sh
bash tests/buddy.sh
bash tests/stress.sh
# 临时磁盘映像测试，需要本机支持 hdiutil
bash tests/exfat.sh
# 可选：用历史标签生成 1.95 样本，再由 1.95b 还原；请使用未占用的目录
git worktree add --detach ../AgentPort-1.95 v1.95
bash tests/run.sh ../AgentPort-1.95
git worktree remove ../AgentPort-1.95
# 需同级 1.92、1.93 源码和至少 25 GB 临时空间
# 可按上例分别创建 ../AgentPort-1.92 和 ../AgentPort-1.93
bash tests/volume.sh
```

`tests/run.sh` 可接受多个历史版本的源码目录，按目录名后缀识别版本。仓库标签通过原始源码归档导入，各脚本在 Git 中统一设置可执行位。GitHub 自动生成的源码 ZIP 不包含 Git 标签，需完整克隆才能使用 `git worktree`。`tests/exfat.sh` 会创建、挂载并卸载临时磁盘映像；`LARGE=1 bash tests/exfat.sh` 使用数 GiB 合成数据，运行前请确认空间充足。主程序不会自行运行这些测试。

构建生成双架构应用、临时签名和发布 ZIP。测试需 macOS 自带的 sandbox-exec，测试进程禁止网络、真实主目录数据读取和临时测试目录外的文件写入。测试会刻意尝试读取和追加项目中专门创建的边界探针，两次 Operation not permitted 属于预期。回归测试在临时目录内建立模拟主目录，以发布 ZIP 解压后的应用为复制样本，验证压缩、损坏检测、目录冲突、密码错误、切换故障回滚、链接、取消清理、进度单调性与签名。界面测试使用离屏 SwiftUI 组件，按窗口外观验证浅色和深色变化，不修改系统外观，渲染结果位于 build/previews。UI_TEST 只用于测试，发布版本不包含模拟主目录入口。

进度按阶段估算。本机备份为扫描 6%、打包 49%、ZIP 写入及回读各 5%、试还原 27%、清理 6%、收尾 2%。跨卷时先缩放到 80%，其余用于目标写入和校验。打包、展开分别对每个文件附加 32、128 KiB 的元数据成本权重；Timing.swift 独立对当前作业拟合文件和字节速率，不持久化任何路径或计时。单包预览和还原 ZIP 前 20% 用于读取外层；解压最多到 96%，切换完成才到 100%。两次扫描比较文件属性，不是文件系统快照，要求停止所有写入。

## 格式和维护

- Shelf.swift 在认证后生成内存索引和关联图，缓存 48 MiB 正文，溢出项搜索时重读。Transcript.swift 使用 vendor/zstd 原生离线解码。ShelfUI.swift、Reader.swift 接入资料库。PluginShelf.swift 只生成离线留档；Extract.swift 将用户指定内容单独导出。Merge.swift 的 PreferenceSlice 只修补白名单偏好字段。限制和撤销步骤详见使用说明。

- `src/Merge.swift` 和 `src/MergeUI.swift`：独立的离线合并分支。按项还原默认入口。读取包到私有暂存，按同路径内容、任务 ID 或 DSH 会话 ID 比对。默认不选中、不预设冲突决策。先创建结果与原件映射，提交时复核目标并禁止覆盖式重命名，失败尝试逆序回滚。异常终止不能保证事务性。依赖用户退出所有客户端及后台任务，不能用于并发编辑的文件系统。只合并可信归档，导入的工作区、配置与任务可能含有可执行指令。
- 适配依据：本机 DSH 0.4.0-rc.2 的 @deepseek-ai/dsh-schedule README 第 79–141 行、dsh-session-persistence-jsonl README 第 57–79 行及 dsh-base/cordis.patch.yml 第 154–168 行。仅支持默认 JSON schedule v3 表，按任务级处理，并非完整调度器校验器；SQLite 和不识别的表只另存。会话按目录处理，不会合并日志事件或修改内部标识。测试只使用合成数据，未触碰用户配置。

- `src/Workflow.swift`：四步窗口；`src/Versions.swift`：客户端元数据读取和风险比较。Overview.clients 可选，nil 表示旧包，空字典表示未读到版本。主版本或构建号不匹配、CLI 类型不同、无法核对均需确认；提交前再次对比。TEST_FIXTURES 与 UI_TEST 只使用临时目录内的模拟安装位置。

- `src/App.swift`：图形界面、应用运行检查、任务队列。`src/Engine.swift`：目录清单、排除项、文件树流。内置目标路径同时作为归档 ID；如需兼容旧包，请勿直接删除已有 ID。
- `src/Transfer.swift`：备份后回读、复制同行应用；还原先解压至新暂存区，再在同卷逐目录切换，出错逆序回滚。并非支持断电恢复的原子多目录事务。
- `src/Archive.swift`：1.93 写入固定头 `APORT003`，同时读取 `APORT002` 和 `APORT001`。阻止旧版本忽略轻量包限制及授权保护。头后跟 32 字节随机盐。PBKDF2-HMAC-SHA256 600000 轮；密码先 NFC 再 UTF-8。明文流每 1 MiB 一帧，LZFSE 仅在压缩有效时使用。每帧前缀为明文长度及密文长度（各 UInt32 大端），随后是 AES-GCM 密文及 16 字节认证标签；AAD 为固定头、盐及帧前缀，nonce 为 4 个零字节加 UInt64 大端帧序号。必须以通过认证的空帧结束。归档内含长度前缀 JSON 元数据、递归条目、文件内容和汇总。没有密码恢复服务。

## 数据位置依据

DSH 0.4.0-rc.2 桌面配置根目录来自本机运行环境，WorkBuddy 和 Codex 来自本机目录探测。豆包工作在开发设备上未发现，内置路径参考 [DoubaoWork 的 Mac 数据位置](https://mole.fit/zh/tested-apps/doubao-work) 与 [豆包桌面版工作模式路径](https://github.com/iAmCorey/Wake/issues/86)，请在实际设备上核对。不同版本、安装渠道和迁移过的目录可能不同。
