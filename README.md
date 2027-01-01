<p align="center"><img src="AgentPort-Art/AgentPort-Icon.png" alt="AgentPort" width="100"></p>

# AgentPort · Mac 上的 Agent 离线备份与迁移

**1.95b** · macOS 13+ · Apple 芯片与 Intel 通用 · SwiftUI · 无需服务器

把旧 Mac 上的 Agent 本地资料打成加密备份，在新 Mac 上挑选需要的内容。也可以只找回上周的一段会话或某个文件，不必把整台机器还原到过去。

**[下载 macOS 通用版 · 1.95b（4.55 MB）](https://github.com/cc1983-cc/AgentPort/releases/download/v1.95b/AgentPort-1.95b-Mac.zip)**　·　[正式版与校验清单](https://github.com/cc1983-cc/AgentPort/releases/tag/v1.95b)　·　[原始源码包](https://github.com/cc1983-cc/AgentPort/releases/download/v1.95b/AgentPort-1.95b-Source.zip)　·　[历史版本标签](https://github.com/cc1983-cc/AgentPort/tags)

解压 Mac 运行包即可取得应用。请勿把 GitHub 自动生成的 Source code 当成应用。运行包为本地临时签名，未获 Apple 公证；请核对来源与[文件指纹](docs/CHECKSUMS.md)，不要关闭系统保护。

[图文指南](docs/GUIDE.md) · [更新日志](CHANGELOG.md) · [1.95b 发布说明](docs/releases/v1.95b.md) · [构建与测试](docs/DEVELOPMENT.md) · [安全与隐私](SECURITY.md)

![创建备份：在一处勾选多款本机工具](docs/images/light.png)

## 三步换机

1. **创建备份**：用 `⌘Q` 退出要备份的客户端并停止后台任务，核对应用和工作区，设置密码。程序从最终 ZIP 试还原后再报告完成。
2. **带走备份**：将一份 `AgentPort.app` 和所需的数据 ZIP 放在同一文件夹。密码另外保存；数据 ZIP 无需手动解压。
3. **在新机查看**：在「我的备份」选中 ZIP，输入密码，先「只校验」，再「解锁并浏览」。可以直接导出，也可按项还原，多份备份之间的冲突由你决定。

> **已有资料优先按项还原。**「高级选项」中的完全替换会按目录覆盖，不是合并。请先独立备份目标机。原机、原始 ZIP 和还原前副本应保留到新机验收完成。

## 哪些资料能带走？

| 客户端 | 可识别的本地内容与限制 |
| --- | --- |
| DeepSeek Harness | 本地目录和默认工作区、可识别会话、JSON v3 定时任务、附件和桌面依赖清单。插件支持提取与重装说明，不自动安装。 |
| WorkBuddy | 配置和工作区；项目 JSONL 会话可检索和导出可读副本，不把拆出的聊天写回专有数据库。 |
| Codex、Claude Code | 本地数据和可识别的会话日志；Codex 可选默认工作区。 |
| 豆包工作、豆包、Cursor、Gemini CLI | 以实际检测到的本地位置为准。部分简单 JSON 偏好可分项处理，未知格式和共享数据库可能只能另存。 |

仅处理已选择且可访问的本地数据，不包含客户端安装包、纯云端内容、系统钥匙串或所有第三方依赖。部分项目需手动添加目录。登录与授权需要另行核对；校验成功并不等于插件可运行或客户端会自动识别所有记录。

## 离线与存储

- 备份使用分块压缩和 AES-256-GCM 认证加密，支持读取旧版 `.aport` 与 AgentPort ZIP。普通配置和会话仍可能含秘密，**不要上传个人备份**。密码无法重置。
- 跨卷写入先在本机生成并试还原，再同步、重新打开并回读目标文件。1.95b 修复了 exFAT 首次写入导致的 D06 误报，无需转换旧包。
- 解锁暂存、导出和回滚原件未加密。正常关闭资料库会后台清理暂存。详见[使用说明](使用说明.txt)。

## 从源码构建

在装好 Apple Command Line Tools、Swift 与 macOS SDK 的 Mac 上，从仓库根目录运行：

```bash
bash build.sh
bash tests/run.sh
```

输出为 `release/AgentPort.app` 和 `AgentPort-Mac.zip`。详细测试、历史版本兼容验证与格式见[开发文档](docs/DEVELOPMENT.md)。历史标签按实际交付快照导入，Git 导入时间不是原始发布时间。

## 权利与第三方组件

项目自有代码和品牌素材尚未另行授予开源许可。仓库中所含 Zstandard 解码子集按其 [BSD 许可](vendor/zstd/LICENSE) 提供，见[来源声明](vendor/zstd/NOTICE.md)。各客户端的名称和图标属于相应权利人；本项目为独立工具，不代表官方合作或背书。界面示例使用模拟数据。
