# 官方 Integration 预览

本目录提供飞书文档、Google Drive 文件与 Google Docs 发布三个官方实现的候选包。它们是 Integration SDK 契约的参考接入，不是 Space App 默认安装项；宿主必须由用户显式安装后才出现目标。包仍处于 `0.0.0-preview.1`，不提供发布流程，也不代表真实平台能力已经验收。

## 包与能力

| 包 | Integration ID | 能力 | 平台范围 |
| --- | --- | --- | --- |
| `official/feishu-docs` | `feishu.docs` | 双向 `sync` | 飞书云文档文本快照 |
| `official/google-drive` | `google.driveFiles` | 双向 `sync` | Google Drive 原生文件 |
| `official/google-docs` | `google.docs` | 单向 `publish` | Google Docs 创建与更新 |

三个包都声明 `host-account`，使用宿主托管的 OAuth 2.0 授权与 PKCE S256；SDK 不保存 token、client secret、授权码或 redirect。首个飞书方法与 Google 方法均使用 `user-application`，表示用户提供自己的应用配置。飞书授权与令牌端点固定在 `https://open.feishu.cn`。Google 授权、令牌与 API 分别限定在 `https://accounts.google.com`、`https://oauth2.googleapis.com`、`https://www.googleapis.com` 或 `https://docs.googleapis.com`。

同步包在 prepare 阶段先做本地 identity 映射和计划生成，不发起写请求；materialize 会生成一个条件写入 child。apply 阶段只使用宿主 HTTP 返回的真实 `writeBinding` 构造 confirmed 或 unknown 回执；`possiblySent` 而宿主未认领会抛错，不会伪装成未写入。verify 只读目标并报告 matches-plan、changed、missing 或 unknown。Google Drive 文档明确记录：当前没有权威证据表明存在真正的条件更新 API，因此计划中的版本前置条件仍需宿主授权与平台探针验证，不能视为已成立的平台语义。

Google Docs 是单向发布包，支持创建与更新计划；不做导入或读回双向同步。prepare 不发写请求，apply 区分 confirmed、unknown 与 not-written，verify 只读回操作与目标状态。未知结果不自动重试。

## 当前限制

- 端点、scope、请求映射和平台错误解释来自候选实现，尚未通过飞书或 Google 的隔离真实账号实验。
- 飞书云文档的富文本样式、表格、评论和权限策略未完整映射；首版只处理批准的文本快照。
- Google Drive 首版只处理原生文件的媒体内容，不做文件夹结构迁移或多资源事务。
- Google Docs 首版只发布文本快照，不做 Space 富文本块映射或导入。
- `google.driveFiles` 是公开 ID；包元数据校验已允许首段后的大小写字母，协议身份本身不区分大小写规则。
- SDK 与官方包的构建、类型检查和 mock 宿主回归只证明协议结构，不证明授权、真实网络、真实写入或正式宿主验收。
