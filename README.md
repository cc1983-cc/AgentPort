# AgentPort 1.0

macOS 13+ 原生 SwiftUI 工具，不需要第三方依赖或网络服务。最终用户只需解压发布包。操作方法及限制见随包《使用说明》。

## 本地构建和回归测试

在装有 Apple Command Line Tools、Swift 及 macOS SDK 的 Mac 上，在源码目录执行：

```bash
bash build.sh
swiftc -O src/Archive.swift src/Engine.swift src/Transfer.swift tests/Checks.swift -o build/Checks
build/Checks release/AgentPort.app
```

构建生成双架构应用、临时签名和发布 ZIP。测试在系统临时目录内创建模拟的两套主目录，使用命令行参数指定的应用包作为复制样本，不读取真实 Agent 配置。测试覆盖压缩、篡改和截断检测、源目录冲突、错误密码、切换故障回滚、路径和内部链接、取消清理以及复制后的签名校验。

## 格式和维护

- `src/App.swift`：图形界面、应用运行检查、任务队列。`src/Engine.swift`：目录清单、排除项、文件树流。内置目标路径同时作为归档 ID；如需兼容旧包，请勿直接删除已有 ID。
- `src/Transfer.swift`：备份后回读、复制同行应用；还原先解压至新暂存区，再在同卷逐目录切换，出错逆序回滚。并非支持断电恢复的原子多目录事务。
- `src/Archive.swift`：自定义 `.aport` v1。固定头 `APORT001` + 32 字节随机盐。PBKDF2-HMAC-SHA256 600000 轮；密码先 NFC 再 UTF-8。明文流每 1 MiB 一帧，LZFSE 仅在压缩有效时使用。每帧前缀为明文长度及密文长度（各 UInt32 大端），随后是 AES-GCM 密文及 16 字节认证标签；AAD 为固定头、盐及帧前缀，nonce 为 4 个零字节加 UInt64 大端帧序号。必须以通过认证的空帧结束。归档内含长度前缀 JSON 元数据、递归条目、文件内容和汇总。没有密码恢复服务。

## 数据位置依据

DSH 0.4.0-rc.2 桌面配置根目录来自本机运行环境，WorkBuddy 和 Codex 来自本机目录探测。豆包工作在开发设备上未发现，内置路径参考 [DoubaoWork 的 Mac 数据位置](https://mole.fit/zh/tested-apps/doubao-work) 与 [豆包桌面版工作模式路径](https://github.com/iAmCorey/Wake/issues/86)，请在实际设备上核对。不同版本、安装渠道和迁移过的目录可能不同。
