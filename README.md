# Integration SDK 内部预览

本包是 Space Text Integration 的私有协议试验，尚未发布，不附带公开使用许可证。`private: true`，`make release` 始终失败。不要将这些候选接口视为稳定的公开 API。

Integration 作者只需 TS/JS 工具链；SDK 维护与完整验证需要 Node.js 22 以上、npm 和 Swift 6。Swift 宿主直接消费固定源码，无需 Node、npm 或生成器；包可独立放在任意目录，完全不读取父仓库源码。使用 `make install` 安装锁定依赖后使用 `make help`、`make dev`、`make lint`、`make build`、`make test`、`make pack` 和 `make release-check`。`pack` 构建本地产物；`release-check` 检查代码、生成物、双端契约和真实包消费者，不发布。没有安装生命周期脚本，也不在安装时加载 Integration 模块。

## 单一协议正本

`schema/protocol-v1.schema.json` 使用 JSON Schema 2020-12。所有安全结构封闭，未知字段、版本和结果值拒绝；身份为字符串，可保留超出 JavaScript 安全整数范围的平台 ID。信封包含宿主与协议版本、调用/任务/操作/Integration/包身份、阶段、截止时间、取消引用和有界能力引用。`x-wireLimits` 是两端共同使用的传输限制：UTF-8 最大 65536 字节，容器嵌套最多 16 层。字符串长度以 Unicode 标量计数；键和值中的未配对 UTF-16 surrogate 拒绝，不能先替换成 U+FFFD 掩盖差异。

`make build` 从正本生成 TypeScript 类型、字节限制和 Swift 逐字段校验器。Swift 的阶段与服务三个 Data 入口先限制帧大小并验证原始 UTF8，再进行 JSON 与结构校验，只暴露已经校验的 JSON；没有第二套手写 Codable 模型。生成器仅支持当前正本使用的子集，遇未知约束立即失败，不能静默忽略。生成物纳入版本控制，`make lint` 检查漂移、TypeScript 类型与 JavaScript 语法。

Node 开发工具从 `@spacetext/integration-sdk/protocol-node` 导入 `parseEnvelope(json)`；返回阶段判别联合。跨边界必须先校验，TS 类型声明不能替代运行检查。Swift 消费者通过包的 `IntegrationProtocol` library product 导入 `IntegrationProtocol` 并调用 `ValidatedEnvelope(data:)`；Swift tools 6，最低部署声明为 macOS 13。不需要复制生成源码或引入 JSON Schema 运行时依赖。

同步阶段另提供 `parseSyncPrepareRequest`、`parseSyncPrepareResponse`、`parseSyncApplyRequest`、`parseSyncApplyResponse`、`parseSyncVerifyRequest` 与 `parseSyncVerifyResponse`。入口先执行严格 UTF-8、帧字节上限和封闭结构校验，再核对跨字段关系：分析输入与比较结果的双方基线同时存在或同时缺失，计划上下文与分析身份一致，计划提案的 `write` 与 `children` 互斥且与 `effect` 一致，最终 `SyncPlan` 的 childID、slotID 唯一且前置引用只指向更早的 child，`apply` 当前 child 与计划项一致，接收的 predecessor 回执精确覆盖当前项声明的已确认前项，解析后的目标与版本来自对应回执，`writeBinding` 是本次 claim 的唯一原生引用，其 `childID` 和 `planDigest` 对应当前计划与 child，`verify` 的 facts 不重复、不引用计划外 child，并保持发送参数摘要与真实 write binding 一致。响应解析器可传入对应请求，以额外核对信封关联、分析与计划回显、阶段结果类型和 verify binding 继承。

## 一种作者入口

`examples/single-target.mjs` 是完整单向装配样例。作者通过 `defineIntegration({ declaration, modules })` 提交声明和已实现的 `create`、`publish`、`sync`、`import` 模块。每个写模块具备 `prepare`、`apply`、`verify`，缺失模块不填空壳，能力从实际模块生成。模块仅接受普通对象或无原型对象上的三个自身可枚举函数数据属性，拒绝继承方法与 getter；检查后直接捕获函数并冻结，避免检查与复制发生漂移。宿主在受控构建或执行环境加载模块；该入口不是不可信包的安装校验器。

作者入口只依赖纯 JavaScript，不导入 Ajv、Node、Buffer、URL 或 JSON 模块。模块第二参数默认是有限 `HostServices`：`http`、`content` 与 `checkCancelled`。SDK 内部复用运行时 Promise/Data 桥，作者不编写信封、Base64 或分块，不访问 Node、DOM、Swift 或原始凭据。平台条件写入、幂等与回执解释仍由适配器负责。样例先预检固定快照，返回无变化、阻断或计划，再应用获准计划，最后分别报告原操作结果和目标当前状态。远端后来变化时，历史成功仍保留，当前状态标为变化，不重发原写入。

双向同步作者可使用三个纯数据 helper。`createSyncPlanProposal(request, details)` 从已确认的 materialize 请求复制计划上下文、分析身份与 resolution 元数据，只要求作者提供本地候选、准备内容、摘要、损失及可选的 `write` 或 `children`，并按 `effect` 校验远端写入，不生成 Native 分配的 `childID`。`createSyncChildReceipt(request, httpResult, outcome)` 先核对完整 apply 请求，再只从宿主 `http` 返回的 `writeBinding` 构造已认领回执；没有绑定且尚未发送时返回带原因的未认领 `not-written`。`createSyncVerifyResult(request, observation)` 先核对完整 verify 请求，校验返回的 child facts 都属于本次请求且属于当前计划，并只接受请求中已有的真实 write binding。helper 仍不证明授权，宿主继续核对计划摘要、账号、目标、期限和持久化。

计划固定快照、可选账号与目标、Integration/包版本、映射版本、远端前置版本、素材策略、素材句柄和实际去向；回执区分 `confirmed`、`not-written`、`unknown`。本包检查结构；宿主后续执行层负责核对身份关联、计划摘要与授权一致性、截止/取消、资源权限、网络限制、幂等和持久化。仅凭 `reviewGrantID` 字符串或通过 schema 不能证明授权，也不能推进成功基线。

本包不提供 UI、导航、任意路径读取、原始凭据或安装脚本。受限服务是宿主执行能力，宿主仍独立决定内容引用、阶段、账号、去向、请求用途与预算。四种模块共享阶段契约；各操作的产品语义仍由宿主约束，不从一个读取方法推导双向同步。没有真实网络或用户数据写入。

## 官方 Integration 预览

`official/feishu-docs`、`official/google-drive` 与 `official/google-docs` 是三个官方候选接入，分别覆盖飞书云文档双向同步、Google Drive 原生文件双向同步和 Google Docs 单向发布。它们使用宿主托管 OAuth、PKCE S256 与真实同步 helper，但都默认不安装，且真实平台写入尚未验收。详见 [docs/official-integrations.md](docs/official-integrations.md)。

## 受限宿主服务

`content.readRange(reference, offset, length)` 返回字节和总长度，单块最多 32768 原始字节；`read(reference)` 分块组合字节，`readText(reference)` 严格解码 UTF-8。`save(bytesOrText, revision, { source }?)` 隐藏连续分块上传与完整提交，返回宿主生成的不可变内容引用。prepare 仅保存转换内容，verify 必须通过第三参 source 引用本阶段实际获准读取的临时响应，才能保存远端快照；宿主明确批准该请求的只读观察用途，HTTP 方法本身不能授予资格。源、prepared 和跨阶段引用不能冒充远端来源。宿主持久记录响应摘要及范围，不保存凭据或诊断。字节映射由适配器负责；来源内容不覆盖。服务协议的单内容硬上限为 1 MiB，宿主可注入更低的持久内容、暂存、累计字节与期限预算；32768 不是整篇上限。SDK 在分配前检查帧字节数与声明内容长度。

`http({ url, method, headers?, body? })` 使用可选内容引用作为正文，响应区分 `result`、`sendState`、可选 `httpStatus`、有限非秘密 `headers` 与临时 `body` 引用。用 `content.read` 或 `readText` 读取响应；需要持久保存时另调用 `save`。宿主决定账号、凭据注入、允许的端点、方法和用途；HTTP 200 不自动生成成功回执，GET 也不自动获得无副作用保证。apply 正文只能引用审阅计划的 preparedContent 或获准资源。`checkCancelled()` 只检查当前阶段。

阶段和服务仍在同一 schema 正本中，分别使用 `parseEnvelope`、`parseHostServiceRequest`、`parseHostServiceResponse`；Swift 对应 `ValidatedEnvelope`、`ValidatedHostServiceRequest`、`ValidatedHostServiceResponse`。两类入口互拒；服务不接受脚本自报的任务、账号、grant、路径或期限。Base64 按 RFC 4648 校验字母表、填充和零 pad bits。宿主按当前持久阶段请求重新授权，每次异步返回和内容提交再次核验；取消、断连与到期释放未完成暂存和临时响应，未知写入只经独立核对恢复。

## 验证与限制

`fixtures/contract.json`、`fixtures/host-services.json` 与 `fixtures/wire-bytes.json` 是双端共用的阶段、服务及原始字节正反 wire 样例；Node 测试和实际 `swiftc` 编译运行验证同一输入。另有单向平台模拟测试，覆盖固定快照、预检无副作用、未知写入核对、后续编辑以及无变化/冲突。`make test` 需要先 `make build`。这些是协议基础验证，不等于实际平台或正式宿主验收。

采用 [JSON Schema 2020-12](https://json-schema.org/draft/2020-12/schema) 的封闭数据协议与 [Ajv](https://ajv.js.org/guide/getting-started.html) 的缓存编译校验；类型生成器使用 [json-schema-to-typescript](https://github.com/bcherny/json-schema-to-typescript)。Swift 选择针对本协议生成直接校验，避免引入通用 schema 引擎。新增 schema 关键词需要先扩充生成器与双端反例。每个已接受的约束及其组合都必须落实；当前生成器拒绝枚举与字符串长度约束组合，不能因分支选择而漏掉合取条件。跨语言解析器可能对 JSON 转义有不同容忍度；契约反例必须同时覆盖未配对高/低 surrogate 和有效 pair，错误 UTF-16 不进入类型校验或身份比较。

内部 runtime 探针通过 `make test-runtime ENGINE=/absolute/path/to/probe` 显式启用。`make build` 用锁定的 esbuild 生成 `dist/reference.iife.js`，其 `SDKReference.run()` 执行单向预检、未知写入、核对与后续编辑场景。默认测试用 Node vm 直接执行这一真实 bundle，移除 URL/Buffer 等环境能力；这不能代替真实 runtime。未给 `ENGINE` 时报告 `not-requested`。探针 CLI 的参数和输出只是内部验证约定；检查成功退出、完整预期数据、恢复标志和实际进程身份，并将二进制/bundle 摘要保存在 `.build/runtime-report.json`。包不硬编码或读取父仓库路径。SDK 自身不声明安装生命周期脚本；开发依赖的安装行为遵守 npm 自身策略。

`make consumer-check` 在统一产物锁内依次构建、真实打包，在仓库外临时目录执行 `npm install --ignore-scripts`，再编译并运行版本化的 TypeScript 消费者，以及合法 wire、未知字段、未配对高/低 surrogate 与有效 pair 的 JavaScript 消费者。消费者源码在 `tests/consumer/`；结构化证据 `.build/consumer-report.json` 记录包版本、tarball SHA256 和每步实际退出码，临时安装目录随后清理。`release-check` 包含相同步骤，不以 pack dry-run 代替消费者。

`make dev`、`install`、`build`、`pack`、`consumer-check`、`release-check`、`test-runtime` 共用 `.build/artifacts.lock`，覆盖完整操作；内部步骤串行，不递归获取锁。`install` 执行 `npm ci --ignore-scripts`。锁冲突明确失败并保留他人锁；watch 在退出前一直持锁。仅支持 Unix/macOS 开发验证；每个子命令创建独立进程组，SIGINT/SIGTERM 转发给整个组，有限宽限期后 SIGKILL，并确认该组已退出才释放自身锁。无法确认退出时保留锁而不是放行其他写入。`make lock-check` 实测 watch 互斥、失败和信号释放，以及真实 npm→shell→持续写入子孙进程在 SIGTERM/SIGINT 后全部停止且释放锁后不再写入，将结果写入 `.build/artifact-lock-report.json`。进程异常被强制终止时先确认 owner 进程已经退出，再人工处理残留锁。

执行外部 runtime CLI 时只传 `PATH=/usr/bin:/bin`，不继承 HOME、令牌或调用者的其他环境变量。失败路径也写证据，因此用独立临时目录的失败 CLI 与非敏感假标记测试环境隔离；负例不会覆盖真实 runtime 报告。

`authentication: 'none'` 的接入不提供账号 provider，也不出现账号步骤；请求和计划省略 `accountID`，不制造匿名或占位账号。已连接账号场景保留真实账号引用；字段存在时仍必须是非空字符串。宿主后续按认证声明核对账号缺省与绑定，不能以字段可选为由绕过已连接账号的身份保护。

`make swift-check` 在同一产物锁内用 `.build/swiftpm` 实际构建 Swift package；随后只复制 `Package.swift` 与 `swift/` 到仓库外临时 SDK（无 node_modules、package.json 或生成器），由另一份 Swift package 通过本地 path 依赖真正 `import IntegrationProtocol`，逐项核对 `fixtures/contract.json` 全部合法与非法输入。Swift 子进程只接收固定 PATH 和临时 HOME。消费者源码位于 `tests/swift-consumer/`，结构化报告在 `.build/swift-consumer-report.json`；独立消费者 scratch 与临时副本随后清理。该检查也纳入 `release-check`。维护检查由 Node 协调，但实际 Swift package 及宿主构建不运行 Node。

计划的 `preparedContent` 是必需的固定内容句柄：原文件直传可以复用 `snapshot`，转换内容则先交宿主持久保存后使用另一个句柄。`apply` 读取获准的准备产物，不重新转换或把 planID 当储存索引。`verify` 可返回实际读回的 `remoteSnapshot`；样例为模拟远端内容创建独立读回句柄，测试按该句柄读到实际模拟目标字节，不能用本地源快照伪造远端基线。

意图已经保存但回执丢失时，`verify` 请求可以省略 `receipt`，作者适配器按原 `operationID` 查询实际操作，不制造 reconciliation token，也不重新 apply。有回执时，样例核对原操作身份关联；没有读回快照时明确省略 `remoteSnapshot`。结构校验通过、历史操作成功或当前目标匹配均不证明授权或允许提交双基线；宿主还须校验确切计划、账号、目标、真实可读快照和本地保存等条件。本 SDK 样例使用 mock 平台，不代表真实平台能力或正式执行验收。

## 作者 CLI 与本地 ZIP

预览工具 `space-integration create/check/build/pack` 随 `make pack` 产生的 SDK npm tarball 提供；包仍是 private，没有公开 registry 安装或发布流程。CLI 需要 Node.js 22 以上。维护者用 `make pack` 构建 SDK tgz，作者先在工具目录安装这个实际文件：

```sh
npm install --ignore-scripts /absolute/path/spacetext-integration-sdk-0.0.0-preview.1.tgz
./node_modules/.bin/space-integration create my-integration --typescript
cd my-integration
npm install --ignore-scripts /absolute/path/spacetext-integration-sdk-0.0.0-preview.1.tgz
./node_modules/.bin/space-integration check
./node_modules/.bin/space-integration build
./node_modules/.bin/space-integration pack
```

JavaScript 作者将 `--typescript` 换成 `--javascript`。`create` 只创建新目录，不联网、不安装、不执行脚本。已有目录会拒绝。路径须使用真实规范路径，不能经过符号链接；在 macOS 临时目录可先用 `pwd -P` 取得规范路径。`check/build/pack [project]` 默认使用当前目录，不读取作者的 tsconfig，不执行 npm scripts，也不加载或运行作者模块。类型检查和打包通过不表示 Integration 运行成功或获得宿主权限。

模板只实现 publish：未配置平台适配器时，prepare 阻断、apply 明确未写入、verify 保持未知；不会生成 sync/import 空壳。作者替换方法体完成平台逻辑，并保留三个阶段。入口固定为 `src/index.ts` 或 `src/index.js`，只允许其中一个；必须通过真实 SDK 命名导入 `defineIntegration`，然后直接 `export default defineIntegration({ declaration: { ... }, modules: { ... } })`。声明、模块和阶段必须写为内联字面量，阶段使用方法或内联函数；计算键、spread、getter、重复键、变量声明转接和动态元数据会拒绝。函数体静态解析和类型检查，但不会求值。显式 `eval`、`Function(...)`、`new Function(...)` 会静态拒绝；这些诊断不能证明不存在其他动态代码或构造器调用，不能替代宿主沙箱。模块能力只由实际模块键生成。

`package.json` 的 `version` 是包版本唯一来源。展示信息放 `spaceIntegration: { displayName, description, icon? }`，可选图标只能为项目根 `icon.png`。作者声明维护 id、mappingVersion、contentTypes、authentication、networkOrigins；构建器注入 packageVersion 和固定 hostAPIVersion `'1'`。直接调用 SDK 的旧用法仍可显式传两项；运行时仍要求完整版本，省略版本的作者源码须经 CLI 构建后才可执行。CLI 构建会统一使用 package.json 版本。

首版依赖限定 SDK 纯作者入口和 `src/` 内相对 TS/JS 模块，不支持任意 npm 包、Node/native、DOM、动态 import/require、三斜线或 JSDoc import 类型引用、声明文件覆盖或类型抑制指令。源码最多 128 文件、合计 1 MiB；任何符号链接、越界路径、未解析依赖或非常规文件（含 FIFO）都会拒绝；读取使用非阻塞打开与普通文件检查，并在实际读取时强制字节上限，文件检查后增长也不会读超限内容。工具先读取受限源码并验证闭包，再复制到安全临时目录运行固定 strict/noEmit/allowJs/checkJs 类型检查，无 Node/DOM 类型，不读取作者 extends/plugins。第三方平台逻辑应放在 src 内，使用宿主最终提供的受限服务；这不是通用 Node 打包器。

`build` 生成独立的 `dist/integration.js`，入口为 `SpaceIntegration.default` 的 neutral IIFE，以及 `dist/integration.json` 和可选图标；脚本不包含 CLI、Ajv、Node 或压缩工具。构建压缩移除临时路径注释，并以内联方式保留 `@license`、`@preserve`、`/*!` 法律注释；作者负责相对源码及平台适配器的许可合规，SDK 的私有预览不授予公开使用许可。最终 bundle 最大 1 MiB。PNG 结构约束参考 [W3C PNG 第三版](https://www.w3.org/TR/png-3/#5ChunkOrdering)。PNG 仅支持静态图标，解码前逐块验证长度、CRC、唯一首 IHDR、连续 IDAT、调色板/透明度顺序与唯一末 IEND，拒绝重复头和动画；交给图像解码器前，按颜色/位深及非交错扫描线或 Adam7 七个 pass 精确计算解压字节数，使用 Node `inflateSync` 的 `maxOutputLength` 限制并验证实际长度；解码后再次核对尺寸。PNG 必须可解码，尺寸 1..1024 像素、最多 256 KiB。输出目录只能包含这些专属文件，不能复用其他构建目录。

`pack` 重新检查并从本次内存构建生成 `<id>-<version>.spaceintegration.zip`，不信任旧 dist。根目录只含 integration.json、integration.js 和可选 icon.png，固定顺序、时间与普通文件权限，不带源码、依赖、hooks 或安装脚本。metadata 正本为 `schema/package-v1.schema.json`；packageFormatVersion 为 1、entryPoint 为 integration.js，files 保存脚本和图标的实际字节数与 SHA256，JSON 不自摘要。摘要验证内容一致性，不证明发布者身份、授权或行为安全。

build 和 pack 都先完整生成新结果再替换自身产物；检查失败会保留旧 dist/ZIP。项目 `.space-integration.lock` 防止同时修改产物，冲突立即失败；进程异常退出时先确认 owner 已结束，再处理残留锁。SDK 维护命令仍使用独立 `.build/artifacts.lock`。

维护者可运行 `make author-create PROJECT=/absolute/new/project LANGUAGE=--javascript`，以及 `make author-check/author-build/author-pack PROJECT=/absolute/project`。`make author-pack` 是作者 ZIP；`make pack` 是 SDK tgz。`make author-test` 在 SDK 统一锁内构建并在仓库外仅安装生产依赖，验证 TS/JS 全链路、标准 ZIP 字节、严格反例及顶层副作用不执行。CLI 不发布、不自动安装或启动 Space Text；手动安装仍须由宿主独立检查包、声明和真实模块。

`make test-swift` 单独运行现有 Swift 协议夹具入口；用于 Node 预期红测导致 `make test` 尚未收集 Swift 用例时留存独立结果。`make test` 的完整执行顺序保持不变。

帧仅接受严格 UTF8 与 JSON 语法，拒绝 UTF16/32、帧首 BOM、raw NUL、非法编码及对象/数组尾逗号；JSON 字符串中的合法转义仍按 schema 校验。Node 协议入口可直接接收 `Uint8Array`，不能先用替换非法字节的字符串转换。文档内容的 BOM、NUL 与 Unicode 不适用帧限制，仍由内容 codec 保真处理。

## 标准配置与独立查询

固定目标的最小 publish 不需要配置或提供者，原有模板保持不变。需要原生配置表单、账号身份、位置列表或独立读取时，在同一个 `defineIntegration` 入口按需增加声明和实际方法：

```ts
export default defineIntegration({
  declaration: {
    id: 'example.documents', mappingVersion: '1', contentTypes: ['text/plain'],
    authentication: 'none', networkOrigins: [],
    configuration: { fields: [
      { id: 'folder', role: 'location', kind: 'location', label: 'Folder', required: true },
    ] },
  },
  providers: {
    locations: {
      async query(request, services) {
        await services.checkCancelled();
        return { items: [{ id: 'root', name: 'Root', expandable: false, selectable: true }] };
      },
    },
  },
  modules: {
    publish: {
      async prepare() { return { status: 'blocked', code: 'unsupported', reason: 'Configure a platform adapter' }; },
      async apply(request) { return { status: 'not-written', operationID: request.operationID, reason: 'Not configured' }; },
      async verify() { return { originalOperation: 'unknown', currentTarget: 'unknown' }; },
    },
  },
});
```

字段类型为 `text`、`url`、`choice`、`boolean`、`location`；公共字段含稳定 `id`、`role`、`label`、`required` 和可选 `dependsOn`。`role` 取 title、location、mode、resource-policy、alias、extension，宿主复用对应原生语义，不接受布局、控件、路由或回调。choice 需要非空且值唯一的 `{ value, label }` options，默认值必须在其中；boolean 默认值为布尔值，text/url/choice 默认值为字符串，location 无默认值。URL 默认值必须是声明 origin 内的 HTTPS 地址，不含凭据、query 或 fragment。依赖必须存在且无环，字段最多 32 个；秘密不属于普通配置字段。

| 可选方法 | 主要输入 | 返回值 |
| --- | --- | --- |
| `configuration.validate` | `payload.values` 的 `{ fieldID, value }` 数组及可选 accountID | `{ errors: [{ fieldID, code, message }] }`；code 为 required、invalid、unavailable、permission-denied |
| `account.resolve` | 宿主已绑定的 accountID 与声明的 methodID | `{ status: 'connected', subjectID, displayName }` 或 unavailable |
| `locations.query` | 已声明的 location fieldID、当前 values、可选 accountID/search/parentID/cursor | `{ items, nextCursor? }`；item 含 id、name、expandable、selectable，可选 description/unavailableReason |
| `remote.read` | 固定 targetID、values、可选 accountID/expectedRevision | `{ status: 'snapshot', remoteID, revision, content }` 或 unavailable |

unavailable 的 reason 限定为 not-found、permission-denied、authentication-required、unsupported、changed。位置页最多 100 项，字段错误和值最多 32 项。字符串、游标与账号引用都有 schema 上限。提供者输入包含完整请求上下文，返回值只写业务 payload，服务参数沿用 `HostServices`；不需要作者拼 wire 响应。remote.read 返回的 remoteID 必须与请求 targetID 相同，content.revision 与返回 revision 相同；指定 expectedRevision 时必须匹配，否则报告 changed。SDK 在调用作者方法前捕获原始 targetID 和 expectedRevision，作者修改请求也不能改变返回结果的身份约束。作者返回结果先序列化并按严格 UTF8、64 KiB 帧限制形成 JSON 普通数据快照；结构和身份校验及最终返回都使用同一快照，不保留作者原对象或 getter。toJSON 的实际输出同样必须满足原目标和版本约束。read 不生成写入回执，不增加 sync/import 能力，也不提交双基线。

方法通过后只捕获自身可枚举函数数据属性；禁止 getter、继承方法和额外方法。configuration/account 声明深冻结，外部后来修改不能改变捕获的方法权限。CLI 从实际方法生成 ZIP metadata 的 `providers`，运行时对应 `providerCapabilities`；两者与写入 `capabilities` 分开。未实现 providers 时，最小包和运行时对象都不增加 providers 清单。CLI 仍静态检查、不运行作者代码，TS 与 JS 使用相同协议。

查询有独立的 `parseProviderRequest` / `parseProviderResponse` Node 入口，Swift 对应 `ValidatedProviderRequest` / `ValidatedProviderResponse`。阶段、服务和提供者帧互拒。请求与响应共同绑定 protocolVersion、hostAPIVersion、requestID、generation、installationID、installationGeneration、integrationID、packageVersion 及 provider；请求另带 deadlineEpochMilliseconds、cancellationID、capabilityReferences 与 payload。安装身份/代际、实际包摘要、账号、请求代际、期限和授权范围必须由宿主的受信上下文核对，脚本自报字段或 schema 通过不证明授权。晚到响应不能覆盖新配置；账号或依赖变化须由宿主失效旧候选。

独立 read 的 content 必须对应本次宿主真实只读观察。现有宿主服务只支持写入阶段 scope，新增提供者查询的运输、调度、生命周期与内容保存授权仍需原生接线；不能把查询假装成 prepare/verify 获得权限。SDK 的模拟调用、生成校验与包消费者验证不表示这些功能已在正式宿主或真实平台可用。

### 宿主托管的认证声明

`authentication: 'none'` 不声明 account，也不实现 account.resolve，不制造匿名账号。`host-account` 可增加 `account: { methods: [...] }`，方法 ID 唯一且最多 8 个。已有 host-account 声明仍可省略新增 account 字段，但省略不自动授予新认证能力。

bearer-token 方法只有 `{ id, kind: 'bearer-token', label }`。OAuth2 方法包含 id、kind、label、authorizationEndpoint、tokenEndpoint、可选 refreshEndpoint、scopes、tokenRequestEncoding（form/json）、clientAuthentication（none/body/basic）、pkce（固定 S256）、clientConfiguration（public-client/user-application）及可选公开 clientID。端点必须在 networkOrigins 内，使用无凭据、query、fragment 的 HTTPS URL；scopes 最多 32 个且唯一。public-client 必须提供 clientID，且 clientAuthentication 为 none。user-application 表示用户提供自己的应用配置，不是额外的认证流程。

token、clientSecret、授权码、PKCE verifier、refresh token 与重定向地址由宿主管理，不进入普通字段、静态包或脚本。仅接受标准顶层 access_token、refresh_token、expires_in，不提供 token 响应路径或 resolver 表达式。特殊端点参数和非标准响应尚不支持，不用任意脚本补洞。声明校验使用 Node `parseProviderDeclarations` 与 Swift `ValidatedProviderDeclarations(data:)` 完整组合入口，输入为 `{ authentication, networkOrigins, configuration?, account? }`。两端同时校验结构与语义：字段 ID 唯一、依赖存在且无环、choice 非空且默认值合法、URL 默认值属于声明 origin、location 类型与用途匹配、账号方法非空且 ID 唯一、OAuth 端点使用声明 origin 内的 HTTPS、public-client 的公开 clientID 与 none 客户端认证、scopes 唯一。字段/方法 ID、依赖、choice 值与 scopes 按原始 UTF8 比较，NFC 与 NFD 形式不自动合并。缺少认证或 origin 上下文不会退回仅结构检查；实际网络权限及账号归属仍由受信宿主核对。

宿主认证必须按 [OAuth 原生应用规范](https://www.rfc-editor.org/rfc/rfc8252.html)使用外部浏览器，并按 [OAuth 安全最佳实践](https://www.rfc-editor.org/rfc/rfc9700.html)绑定 state、S256、预先登记的准确 redirect、预期授权服务器和一次性会话。host-account 字段或桌面内保存的 secret 不能证明客户端身份；插件不能指定任意 redirect、嵌入登录网页或读取 token。SDK 只声明这些边界，浏览器授权和刷新尚未作真实桌面验收。
