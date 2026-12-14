# Integration SDK 内部预览

本包是 Space Text Integration 的私有协议试验，尚未发布，不附带公开使用许可证。`private: true`，`make release` 始终失败。不要将这些候选接口视为稳定的公开 API。

Integration 作者只需 TS/JS 工具链；SDK 维护与完整验证需要 Node.js 22 以上、npm 和 Swift 6。Swift 宿主直接消费固定源码，无需 Node、npm 或生成器；包可独立放在任意目录，完全不读取父仓库源码。使用 `make install` 安装锁定依赖后使用 `make help`、`make dev`、`make lint`、`make build`、`make test`、`make pack` 和 `make release-check`。`pack` 构建本地产物；`release-check` 检查代码、生成物、双端契约和真实包消费者，不发布。没有安装生命周期脚本，也不在安装时加载 Integration 模块。

## 单一协议正本

`schema/protocol-v1.schema.json` 使用 JSON Schema 2020-12。所有安全结构封闭，未知字段、版本和结果值拒绝；身份为字符串，可保留超出 JavaScript 安全整数范围的平台 ID。信封包含宿主与协议版本、调用/任务/操作/Integration/包身份、阶段、截止时间、取消引用和有界能力引用。`x-wireLimits` 是两端共同使用的传输限制：UTF-8 最大 65536 字节，容器嵌套最多 16 层。字符串长度以 Unicode 标量计数；键和值中的未配对 UTF-16 surrogate 拒绝，不能先替换成 U+FFFD 掩盖差异。

`make build` 从正本生成 TypeScript 类型、字节限制和 Swift 逐字段校验器。Swift 的 `ValidatedEnvelope(data:)` 在 JSON 解码后进行严格运行校验，只暴露已经校验的 JSON；没有第二套手写 Codable 模型。生成器仅支持当前正本使用的子集，遇未知约束立即失败，不能静默忽略。生成物纳入版本控制，`make lint` 检查漂移、TypeScript 类型与 JavaScript 语法。

Node 开发工具从 `@spacetext/integration-sdk/protocol-node` 导入 `parseEnvelope(json)`；返回阶段判别联合。跨边界必须先校验，TS 类型声明不能替代运行检查。Swift 消费者通过包的 `IntegrationProtocol` library product 导入 `IntegrationProtocol` 并调用 `ValidatedEnvelope(data:)`；Swift tools 6，最低部署声明为 macOS 13。不需要复制生成源码或引入 JSON Schema 运行时依赖。

## 一种作者入口

`examples/single-target.mjs` 是完整单向装配样例。作者通过 `defineIntegration({ declaration, modules })` 提交声明和已实现的 `create`、`publish`、`sync`、`import` 模块。每个写模块具备 `prepare`、`apply`、`verify`，缺失模块不填空壳，能力从实际模块生成。模块仅接受普通对象或无原型对象上的三个自身可枚举函数数据属性，拒绝继承方法与 getter；检查后直接捕获函数并冻结，避免检查与复制发生漂移。宿主在受控构建或执行环境加载模块；该入口不是不可信包的安装校验器。

作者入口只依赖纯 JavaScript，不导入 Ajv、Node、Buffer、URL 或 JSON 模块。平台操作参数是作者自定义的泛型接口；样例注入读取目标、条件写入与核对的模拟平台适配器，不是宿主承诺的通用 CAS 服务。正式宿主将来提供受限服务，平台条件写入语义仍由适配器负责。样例先预检固定快照，返回无变化、阻断或计划，再应用获准计划，最后分别报告原操作结果和目标当前状态。远端后来变化时，历史成功仍保留，当前状态标为变化，不重发原写入。

计划固定快照、可选账号与目标、Integration/包版本、映射版本、远端前置版本、素材策略、素材句柄和实际去向；回执区分 `confirmed`、`not-written`、`unknown`。本包检查结构；宿主后续执行层负责核对身份关联、计划摘要与授权一致性、截止/取消、资源权限、网络限制、幂等和持久化。仅凭 `reviewGrantID` 字符串或通过 schema 不能证明授权，也不能推进成功基线。

本切片不提供 UI、导航、任意路径读取、原始凭据、安装脚本、HTTP 代理、正式隔离 runtime 或宿主接线。四种模块共享阶段契约；各操作的产品语义仍由宿主约束，不从一个读取方法推导双向同步。没有真实网络或用户数据写入。

## 验证与限制

`fixtures/contract.json` 是双端共用的正反 wire 样例；Node 测试和实际 `swiftc` 编译运行验证同一输入。另有单向平台模拟测试，覆盖固定快照、预检无副作用、未知写入核对、后续编辑以及无变化/冲突。`make test` 需要先 `make build`。这些是协议基础验证，不等于实际平台或正式宿主验收。

采用 [JSON Schema 2020-12](https://json-schema.org/draft/2020-12/schema) 的封闭数据协议与 [Ajv](https://ajv.js.org/guide/getting-started.html) 的缓存编译校验；类型生成器使用 [json-schema-to-typescript](https://github.com/bcherny/json-schema-to-typescript)。Swift 选择针对本协议生成直接校验，避免引入通用 schema 引擎。新增 schema 关键词需要先扩充生成器与双端反例。每个已接受的约束及其组合都必须落实；当前生成器拒绝枚举与字符串长度约束组合，不能因分支选择而漏掉合取条件。跨语言解析器可能对 JSON 转义有不同容忍度；契约反例必须同时覆盖未配对高/低 surrogate 和有效 pair，错误 UTF-16 不进入类型校验或身份比较。

内部 runtime 探针通过 `make test-runtime ENGINE=/absolute/path/to/probe` 显式启用。`make build` 用锁定的 esbuild 生成 `dist/reference.iife.js`，其 `SDKReference.run()` 执行单向预检、未知写入、核对与后续编辑场景。默认测试用 Node vm 直接执行这一真实 bundle，移除 URL/Buffer 等环境能力；这不能代替真实 runtime。未给 `ENGINE` 时报告 `not-requested`。探针 CLI 的参数和输出只是内部验证约定；检查成功退出、完整预期数据、恢复标志和实际进程身份，并将二进制/bundle 摘要保存在 `.build/runtime-report.json`。包不硬编码或读取父仓库路径。SDK 自身不声明安装生命周期脚本；开发依赖的安装行为遵守 npm 自身策略。

`make consumer-check` 在统一产物锁内依次构建、真实打包，在仓库外临时目录执行 `npm install --ignore-scripts`，再编译并运行版本化的 TypeScript 消费者，以及合法 wire、未知字段、未配对高/低 surrogate 与有效 pair 的 JavaScript 消费者。消费者源码在 `tests/consumer/`；结构化证据 `.build/consumer-report.json` 记录包版本、tarball SHA256 和每步实际退出码，临时安装目录随后清理。`release-check` 包含相同步骤，不以 pack dry-run 代替消费者。

`make dev`、`install`、`build`、`pack`、`consumer-check`、`release-check`、`test-runtime` 共用 `.build/artifacts.lock`，覆盖完整操作；内部步骤串行，不递归获取锁。`install` 执行 `npm ci --ignore-scripts`。锁冲突明确失败并保留他人锁；watch 在退出前一直持锁。仅支持 Unix/macOS 开发验证；每个子命令创建独立进程组，SIGINT/SIGTERM 转发给整个组，有限宽限期后 SIGKILL，并确认该组已退出才释放自身锁。无法确认退出时保留锁而不是放行其他写入。`make lock-check` 实测 watch 互斥、失败和信号释放，以及真实 npm→shell→持续写入子孙进程在 SIGTERM/SIGINT 后全部停止且释放锁后不再写入，将结果写入 `.build/artifact-lock-report.json`。进程异常被强制终止时先确认 owner 进程已经退出，再人工处理残留锁。

执行外部 runtime CLI 时只传 `PATH=/usr/bin:/bin`，不继承 HOME、令牌或调用者的其他环境变量。失败路径也写证据，因此用独立临时目录的失败 CLI 与非敏感假标记测试环境隔离；负例不会覆盖真实 runtime 报告。

`authentication: 'none'` 的接入不提供账号 provider，也不出现账号步骤；请求和计划省略 `accountID`，不制造匿名或占位账号。已连接账号场景保留真实账号引用；字段存在时仍必须是非空字符串。宿主后续按认证声明核对账号缺省与绑定，不能以字段可选为由绕过已连接账号的身份保护。

`make swift-check` 在同一产物锁内用 `.build/swiftpm` 实际构建 Swift package；随后只复制 `Package.swift` 与 `swift/` 到仓库外临时 SDK（无 node_modules、package.json 或生成器），由另一份 Swift package 通过本地 path 依赖真正 `import IntegrationProtocol`，逐项核对 `fixtures/contract.json` 全部合法与非法输入。Swift 子进程只接收固定 PATH 和临时 HOME。消费者源码位于 `tests/swift-consumer/`，结构化报告在 `.build/swift-consumer-report.json`；独立消费者 scratch 与临时副本随后清理。该检查也纳入 `release-check`。维护检查由 Node 协调，但实际 Swift package 及宿主构建不运行 Node。

计划的 `preparedContent` 是必需的固定内容句柄：原文件直传可以复用 `snapshot`，转换内容则先交宿主持久保存后使用另一个句柄。`apply` 读取获准的准备产物，不重新转换或把 planID 当储存索引。`verify` 可返回实际读回的 `remoteSnapshot`；样例为模拟远端内容创建独立读回句柄，测试按该句柄读到实际模拟目标字节，不能用本地源快照伪造远端基线。

意图已经保存但回执丢失时，`verify` 请求可以省略 `receipt`，作者适配器按原 `operationID` 查询实际操作，不制造 reconciliation token，也不重新 apply。有回执时，样例核对原操作身份关联；没有读回快照时明确省略 `remoteSnapshot`。结构校验通过、历史操作成功或当前目标匹配均不证明授权或允许提交双基线；宿主还须校验确切计划、账号、目标、真实可读快照和本地保存等条件。本 SDK 样例使用 mock 平台，不代表真实平台能力或正式执行验收。
