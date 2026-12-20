# Actovia iOS 聊天滚动与流式排版专题研究

2026-12-20 · iOS 1.3.0 验收后

## 结论

Actovia 当前采用 SwiftUI 原生聊天列表、按 run 分页、增量 Markdown 和 TextKit 2 原生选择文本。现有架构具备高性能聊天所需的基础，下一步应当通过真机 Instruments 确定每次滚动过程中最昂贵的工作，再按测量结果逐步优化。

源码审查发现三类值得优先验证的成本。

- 历史消息进入视口时，同步 Markdown 解析、段落构建及 TextKit 文字布局会集中发生。长回复作为一个列表项，可能一次构建多个复杂子视图。
- 正在生成时，服务端已经按 40 ms 合并消息，但客户端收到新快照仍需对整个已加载的 transcript 做部分遍历和更新。会话增长后，这部分工作值得进一步隔离。
- 向前翻页时，客户端已经分页，服务端仍读取整个会话的消息行后再切分页面。超长会话中，这部分延迟可能在滑到分页边界时被感知。

本次先修复了长文本基线校正的重复扫描，增加了 Markdown 解析与 TextKit 布局的 Instruments signpost，并修订了 AI 生成正文与 follow-up 时的标点约束。后续在真机取得一份 1.3.0 的初步 trace（见文末），但有效滚动区间尚未确认，因此以下瓶颈排序仍属于源码分析和待验证的假设。

## 1. Stream 的 AI 聊天 UI 与 Actovia

用户提供的 [SwiftUI AI Chat Components](https://getstream.io/blog/swiftui-ai-chat-components/) 展示了 Stream Chat 与 SwiftUI AI 组件的集成，包括聊天消息、Markdown、代码、表格及实时文本显示。Stream 的 [SDK README](https://github.com/GetStream/stream-chat-swift#ai-components) 及 [Agents UI 文档](https://getstream.io/agents/docs/ui/) 还描述了其 AI 能力与组件体系。

具体看文章所使用的 [StreamingMessageView.swift](https://github.com/GetStream/stream-chat-swift-ai/blob/main/Sources/StreamChatAI/UI/Message/StreamingMessageView.swift)，它在流式文本显示层维护字符队列，以默认 5 ms 的 Timer 逐字符追加到 `displayedText`，随后交给 `Markdown(displayedText)` 显示。源码中可以确认它的视觉打字策略，不能由此推导真实帧率。Stream 的 [MessageListView.swift](https://github.com/GetStream/stream-chat-swiftui/blob/develop/Sources/StreamChatSwiftUI/ChatMessageList/MessageListView.swift) 使用 ScrollView、稳定消息 ID、按配置启用的 LazyVStack，以及滚动过程中的分页逻辑。

| 方面 | Stream 示例或 SDK | Actovia 当前实现 |
| --- | --- | --- |
| 列表 | ScrollView / LazyVStack，稳定 ID，分页 | 相同的列表基础，另外有 run 分组、引用和回答版本 |
| 流式文本 | 字符队列及定时显示 | 服务端 40 ms 合并，Markdown 分块缓存，主要重新解析增长中的尾块 |
| Markdown | MarkdownUI 等现成展示组件 | swift-markdown、原生 SwiftUI、TextKit 2，可选择文本及跨段落复制 |
| 富内容 | AI 聊天组件、表格、代码等 | 地图、图片、视频、Artifact、交互式 UI、Tool Cards、引用等 |
| 数据来源 | Stream Chat 和其 AI 集成 | Actovia 服务端、本地历史、断线恢复与桌面同步 |

对于 Actovia，值得借鉴 Stream 的消息组件边界、稳定身份和分页机制。引入完整 SDK 需要重做已有的数据和交互语义，而且文章没有提供能证明滚动性能收益的真机对比。当前可以保持自己的渲染栈，同时学习成熟聊天组件对行级更新的管理方式。

## 2. Apple 的原生滚动性能建议

Apple 在 [WWDC26 的 Lazy Stack session](https://developer.apple.com/videos/play/wwdc2026/321/) 解释了 SwiftUI 懒加载列表如何估算尚未出现的项高度、预取即将出现的视图，以及为什么视图出现后才执行大量工作或改变高度会影响滚动体验。稳定的子视图数量和 identity 有助于预取与定位，必须跨滚动保留的状态适合存放在行视图外部。

Apple 也在 [WWDC26 SwiftUI Q&A](https://developer.apple.com/videos/play/wwdc2026/8006/?time=977) 讨论 UICollectionView 与 SwiftUI 懒加载的选型。SwiftUI 的预取机制也能在滑动到下一项前完成部分工作。是否迁移应结合实际 profile，而不能仅凭 UI 框架名称判断性能。

[SwiftUI 性能诊断指南](https://developer.apple.com/documentation/xcode/understanding-and-improving-swiftui-performance) 推荐利用 SwiftUI Instruments 中的更新时长、view body、布局和更新依赖关系找出实际热点。[高性能滚动栈指南](https://developer.apple.com/documentation/swiftui/creating-performant-scrollable-stacks/) 推荐在真机进行性能分析。

60 Hz 屏幕每帧约 16.67 ms，120 Hz 每帧约 8.33 ms。这是包括系统在内的整个帧预算。ProMotion 的刷新率会动态调整，分析时应记录实际刷新率和 animation hitch，不能只观察平均 FPS。[Apple Animation Hitches](https://developer.apple.com/videos/play/tech-talks/10855/) 定义了可跨等时长或不等时长滚动场景比较的 hitch time ratio，即每秒累计卡顿的毫秒数。

## 3. Actovia 的代码现状与候选热点

### 3.1 历史分页已上线

- 桌面/iOS 共用 `GET /api/v1/chat/:id/page`。默认 10 个 run，允许 1–50；一个 regenerate group 保持完整，超过 64 KiB 的单消息会先传截断版本，并由独立接口补全。
- iOS `ChatDetailViewModel.loadOlder()` 使用 `olderCursor` 向前翻页，后台转换和准备消息，按消息 ID 去重，检查 transcript revision 避免覆盖新产生的消息。`ChatDetailView` 使用可见性和滚动手势触发翻页，通过稳定 ID 维持阅读位置。
- 桌面 `useOlderPages` 与 `useOlderHistoryScroll` 完成等价工作，接近顶部 600 CSS px 时请求上一页。
- 引用与问题索引会覆盖整个 chat，以支持未加载历史的引用编号以及定位某个问答。

当前分页降低了网络传输及手机初次渲染量。但 `loadChatPage()` 调用 `getMessagesByChatId()` 读出所有完整消息，随后根据 run 分组生成页面。并且为每个 run 的问题摘要查找对应 user row 时使用 `rows.find()`。这两部分在非常长的会话下都会增长。优先测量服务器查询、序列化和请求耗时；若成为热点，可分离轻量 run/问题索引与页面消息正文，使用数据库按 cursor 查询本页完整 run，同时以 ID 索引替代逐 run 线性查找。需要保留 regenerate group、`through` 定位及跨页引用编号等契约。

代码定位：[iOS ChatDetailViewModel](../Sources/ChatFeature/ChatDetailViewModel.swift)、[ChatDetailView](../Sources/ChatFeature/ChatDetailView.swift)、[服务端分页](../../actovia/src/main/lib/chat/page.ts)、[API 参数](../../actovia/src/main/lib/server/schemas/chat.ts)、[桌面分页](../../actovia/src/renderer/hooks/use-older-pages.ts)。

### 3.2 首次进入历史消息

`ChatDetailView` 用 `ScrollView`、`LazyVStack`、稳定 run ID 并管理自动跟随底部和用户主动滚动。`AssistantTurnView` 采用 Equatable，不过一个完整回复是一个行内 VStack，包含该回合的 Markdown、卡片及交互内容。对于非常长的一次答案，LazyVStack 只能以该回合为粒度进行懒加载。

`MarkdownView` 的 `@State MarkdownStreamModel` 在 body 中同步计算解析结果。历史回复第一次显示时进行完整 Markdown 解析，再创建段落和内联样式。已解析结果的生命周期依附当前视图，长距离滑动时如果 SwiftUI 释放了行的状态，回来后可能需要重新解析。若首次与重复滚动的 profile 都显示解析热点，考虑在 Chat screen 生命周期内设置有容量上限的已完成文档缓存，并在历史分页完成之后预解析近期可能出现的回复。`MarkdownParseResult` 已是 Sendable，可以在后台准备，避免将整个历史的视图树提前创建出来。

需要对同一原始 Markdown、相同解析配置使用相同缓存键，流式尾部保持现有增量模型，并记录缓存命中率及 RSS。缓存的后台调度要服从用户滚动和页的生命周期，限制任务并发，避免预取工作本身导致卡顿。

代码定位：[AssistantTurnView](../Sources/ChatFeature/AssistantTurnView.swift)、[MarkdownView](../Sources/MarkdownKit/MarkdownView.swift)、[MarkdownStreamModel](../Sources/MarkdownKit/MarkdownStreamModel.swift)。

### 3.3 TextKit 文字测量与段落基线

我们使用原生 UITextView 和 TextKit 2 绘制已完成的富文本，使用户能够长按选词、跨段落选择与打开链接。多个连续段落合并为一个 attributed text run，以保留自然的选择范围。`MarkdownRunSnap` 控制从流式 SwiftUI Text 到最终可选择文本时的段落基线稳定性。

当前宽度的首次布局需要取得行几何信息、执行基线校正、测量校正后的文本，并由 UITextView 绘制。`SelectableText.Coordinator` 已在当前 view 生命周期内缓存测量结果与校正文本。非常长的多段落回复是否在这些阶段消耗大量主线程时间，需要 trace 验证。

本次把 `MarkdownRunSnap` 中按段落遍历全部文本行的逻辑改为按文档顺序找相交的行。在普通有序文本布局中，段落与行的匹配从 O(段落数 × 行数) 降到接近 O(段落数 + 行数)，并移除了每段为计算 bottom 创建的中间数组。保留原基线校正公式，并将像素基线测试扩展到 120 段布局。此处的算法成本下降已由代码确认，实际滚动流畅度等待真机测量。

后续若宽度测量仍是主热点，可评估共享、限量的测量缓存。其键需要覆盖文本及样式、宽度、显示 scale、Dynamic Type、引用图标等。若超长回复布局仍远超帧预算，再评估按自然段落组分段显示，并验证跨段选择和流式结束时的位置稳定。

代码定位：[MarkdownTextRun](../Sources/MarkdownKit/MarkdownTextRun.swift)、[SelectableText](../Sources/MarkdownKit/SelectableText.swift)。

### 3.4 流式更新和富卡片

服务端的 `STREAM_FLUSH_INTERVAL_MS = 40` 将连续更新合并为约 25 Hz 的流式事件。`MarkdownStreamModel` 已经缓存完成的块，在增长时主要针对尾块解析。现有实现没有必要叠加逐字符 Timer。

`ChatDetailViewModel` 在新消息帧到来时对加载的消息重新分组，`RunGrouper.Cache` 已复用完成的回合，不过遍历、交互式答案索引以及部分工具状态更新仍存在。长会话中应该衡量每帧 regroup 时长，并在证据支持时把增长中的 run 与稳定历史数据更新隔离，只在需要时变更历史索引。

地图、股票预览等已使用 `DeferredTranscriptPreview` 在滚动时保留占位区域、延迟重预览；部分研究、Computer Use 和图像生成卡片采用 `SettledTranscriptContent` 延迟内容切换。下一步主要查找尚未延迟的图片解码、视频缩略图、地图与交互卡片的创建和布局是否出现明显峰值。占位高度应稳定，缩略图按实际显示尺寸解码并缓存。

代码定位：[SSE 合并](../../actovia/src/main/lib/server/routes/chat-sse.ts)、[ChatDetailViewModel](../Sources/ChatFeature/ChatDetailViewModel.swift)、[ToolCardViews](../Sources/ChatFeature/ToolCardViews.swift)。

## 4. 下一阶段的性能实验

| 优先级 | 实验 | 采用条件 |
| --- | --- | --- |
| P0 | 真机分别记录滑动历史、翻页、流式生成的 Instruments trace | 建立 1.3.0 的对照基线 |
| P1 | 已完成 Markdown 文档缓存与有限后台预解析 | Parse Markdown 明显占用滚动主线程 |
| P1 | TextKit 测量缓存、超长回复分段策略 | Layout text lines / Measure text 占主导 |
| P1 | 隔离最新 run 更新、减少全量 regroup | 历史越长流式更新越慢 |
| P1 | 服务端按 run 实现数据库分页 | 到达顶部时出现明显请求延迟 |
| P2 | UICollectionView diffable data source 与 SwiftUI hosting 的可行性原型 | 以上优化后，列表级创建或布局仍然是主要瓶颈 |

迁移到 UICollectionView 会触及消息高度、滚动锚点、键盘、选择文本、搜索定位、重试和图片预览等多条现有路径。P2 应先用相同数据和交互制作原型，确认 hitch ratio 与内存收益，再考虑正式迁移。

## 5. 半角 / 全角标点混排

[W3C 中文排版需求](https://www.w3.org/TR/clreq/) 描述了中文标点的排版宽度与中西文混排，社区的 [中文文案排版指北](https://github.com/sparanoid/chinese-copywriting-guidelines/blob/master/README.en.md) 也鼓励按上下文使用全角或半角标点。半角标点作为英文正文的分隔符时，通常随后使用空格，数字、时刻、文件名和代码中的同一字符则有语义。

业界有确定性的排版工具。[AutoCorrect](https://github.com/huacnlee/autocorrect) 支持 CJK 标点和空格的校正规则，并针对 Markdown、JSON 等文件结构处理。[pangu.js](https://github.com/vinta/pangu.js) 主要处理 CJK 与字母、数字、符号之间的间距。这类规则在编辑写作中很有用，但 AI 回复还包含代码、命令、URL、引用及实时未完成标记，需要限定处理范围。[CSS Text 4 的 text-autospace](https://www.w3.org/TR/css-text-4/#text-autospace-property) 还提供字形之间的排版间距，无法通用于 iOS 的 UITextView，也无法从语义上确定 `08:30` 和 `Day 2:长城` 的差别。

Actovia 原有 [response-format prompt](../../actovia/src/main/lib/ai/response-format-prompt.ts) 已要求 CJK 正文优先全角标点，半角正文标点后留空格。模型仍可能遗漏。初版实验曾实施解析后的自动空格修复，验收后根据产品方要求撤销了这层转换，改由模型直接生成正确文本，使正文、流式展示、follow-up 和复制的文本保持一致。

| 应避免的输出 | 目标生成文本 |
| --- | --- |
| `Day 2:长城与奥森` | `Day 2: 长城与奥森` |
| `地铁,公交。` | `地铁，公交。` 或 `地铁, 公交。` |
| `AirAsia,Thai Lion` | `AirAsia, Thai Lion` |
| `08:30，海拔2,000米，v1.2.3` | 保留原样 |

共享写作 prompt 中加入直接的正面示例，并明确覆盖标题、列表、表格，以及交互组件/follow-up 的可读文本字段。数字、时刻、URL、代码、标识符和引用仍保持原有表达。控制 prompt 总长度在既定预算内。旧答案属于已经生成的数据，显示旧会话时仍会看到原有标点；新请求的效果有待模型实际生成验收。

此外，follow-up 是用户点击后实际发送的消息。它必须以用户已确认的信息和相关记忆为依据，不能替用户决定未提供的出发城市、旅行日期或预算。居住城市可作为规划参考，具体行程的出发地点仍须根据本次需求确认。历史记忆的读取过滤也为行程/建议等请求增加有界的 profile 候选补充，使相关的个人约束有机会被模型筛选，即便问题中没有直接匹配的词。

实际审计一条旅行规划问答时，原始 Memory Retrieval 日志显示候选数与选中数均为 0，并未执行读过滤模型。使用相同问题和当前有效记忆，在本地重跑修改后的词面检索，候选数为 7，且包含相关行程/居住地 profile。这个检查只验证候选召回，没有进行模型付费调用，也尚未验证最终生成的建议。

代码定位：[response-format prompt](../../actovia/src/main/lib/ai/response-format-prompt.ts)、[follow-up prompt](../../actovia/src/main/lib/ai/interactive-blocks-prompt.ts)、[记忆候选检索](../../actovia/src/main/lib/ai/memory/retrieval.ts)。

## 6. 真机验收方案

使用同一台真实 iPhone、相同 iOS 版本、屏幕刷新率设置、字体大小和网络环境，Profile/Release 构建，关闭不必要的后台工作。准备相同的测试会话和固定输出内容，尽量排除模型生成随机性。每个场景执行至少 5 次，分别记录首次滚动与缓存热身后的滚动。测试时确保收集滚动本身的区间，避免把等待模型的静止时间混入 hitch 统计。

| 场景 | 操作 |
| --- | --- |
| 普通会话 | 100 轮短问答，连续上下快速滑动、返回底部 |
| 长 Markdown | 5–10k 字的 CJK 长回复，包含多层标题、段落、表格、代码及引用，首次和重复滑动 |
| 富内容 | 图文、视频、地图、交互 UI 和工具结果混合的会话，跨多个回合快速滚动 |
| 流式回复 | 生成中向上滑动阅读旧回答，再返回底部；对比短会话与多页历史 |
| 翻页与搜索 | 连续加载至少 3 页，快速反向滚动并通过搜索定位远处旧消息 |

Instruments 组合使用 SwiftUI、Time Profiler、Animation Hitches 与 Points of Interest。已存在 `Chat History`、`Chat Submit` 分类，可比较准备与 regroup 时间。本次加入 `Markdown` 分类 `Parse Markdown`、`Layout text lines`、`Measure text` 三个 interval，方便把某个 hitch 对齐到具体的解析或 TextKit 工作。记录内存峰值以及滑动停止后的回落值。

主要验收指标为 hitch time ratio（ms/s）、可见 hitch 数量、p95/p99 帧耗时、Markdown 和 TextKit 在主线程的耗时、分页请求延迟及内存。Apple 的 [XCTest 动画卡顿指标说明](https://developer.apple.com/videos/play/wwdc2020/10077/) 可用于制定回归目标，先争取常见场景达到低于 5 ms/s，再结合设备、场景和刷新率观察是否稳定。平均 FPS 仅作为补充。

功能回归需确认向上翻页无位置跳跃、生成期间用户向上滚动不会被强制拉回、流式结束文字不明显跳动、可跨段选择与复制、引用/链接点击正常、动态字体与深浅色正常，以及富卡片载入不会造成明显高度跳动。

模拟器可以运行解析、基线、分页和流式状态的自动化测试，验证上述改动的功能正确性。性能目标及对照结论必须等到真实设备 trace 后再填写。

## 7. 1.3.0 真机初步记录

在 iPhone 15 Pro Max（iOS 27.2.1，Actovia 1.3.0 build 468）上通过 Instruments Animation Hitches 模板对应用进程成功录制约 45 秒。原始 trace 位于 `/tmp/actovia-ios-performance/1.3.0-468-history-baseline.trace`。

- `hitches` 表无记录，`potential-hangs` 表记录一次 88.76 ms 的潜在交互延迟（录制相对时间 6.626 s）。
- Time Profiler 共有 206 条采样，其中主线程 81 条，大多数集中于第 6 秒。使用 build 468 发布归档中 UUID 一致的 dSYM 解析应用符号后，延迟区间的堆栈包含 `ChatSidebarView.row(for:)`、`ChatListViewModel.refresh()`、`OfflineChatStore.saveList()`、`ChatDetailView.transcript` 和 `TranscriptRows.body`。这是侧边栏刷新、离线列表持久化与 SwiftUI 更新同时发生的线索；后续可具体测量列表刷新是否触发非必要的界面更新，以及文件编码和写入所占主线程时间。
- 该记录尚无确认的持续上下滑动动作，不能作为滚动性能达标或优化前后对比依据。需重新在实际滚动区间采集连续的 CPU/SwiftUI profile，并使用同一 test fixture 比较优化后的构建。

## 8. 本次代码验证

- 首轮 iOS MarkdownKit/ChatFeature 模拟器测试与完整 Actovia 构建通过。撤销标点转换并保留基线校正优化及 signpost 后，MarkdownKit 最终回归通过 214 个测试、31 个 suite。
- 桌面/服务端回归覆盖 Markdown 原有渲染、提示词预算及记忆检索测试。移除标点自动校正后，103 个测试、9 个测试文件通过，`typecheck:node` 通过。
- 优化后真机滚动性能数据仍待采集。此次改动尚未发布。

## 9. 用户辅助的真实滚动采样

2026-12-20 晚，连接同一台 iPhone 15 Pro Max，以 App Store 1.3.0 build 468 实际测试历史滚动与长旅行规划生成过程。较重的 Animation Hitches 记录在计时结束后长时间等待导出，最终保存成功。

| 采样 | 结果 |
| --- | --- |
| 历史滚动 / Animation Hitches | 49 次 app hitch，累计约 3.64 s，最大单次 1.088 s。`potential-hangs` 记录 31 次延迟，其中 10 次 Hang，最长约 1.843 s。|
| 流式生成与滚动 / Time Profiler | 7182 个 CPU 样本，主线程 5919 个；采样显示 UserBubble、ComposerTextView 与 transcript 更新。该模板没有 Animation Hitches 数据。|

历史滚动 trace 中使用发布 dSYM 符号化的主线程热点包括 `MarkdownTableWidth.sizeThatFits`（147 个包含该帧的 1 ms 样本）、`MarkdownWidthCap.sizeThatFits`（126）、`SelectableText.makeUIView` / `MarkdownTextView.init`（84）、`MarkdownRunSnap.snapped`（39）与 `MarkdownTextMeasure.measure`（35 个包含主要地址的样本）。这些是可相互重叠的 inclusive 样本权重，并非每个方法的直接运行时间。卡顿计数和耗时已确认，精确 hitch ratio 仍需对实际手势区间作标注，并排除重型诊断模板的开销。

Thread State 还揭示出多个长时间 Hang 内主线程处于 Blocked 状态，例如 23.416 s 开始的 1.843 s Hang 中约 1.829 s 被标为 Blocked。进一步对齐 context-switch 栈，部分等待始于 `CFRunLoop` 的事件等待，另一个约 970 ms 的等待始于 `CA::Context::commit_transaction` 向渲染服务发送消息。这个数据不能将所有延迟归因到 Actovia 的 Markdown 代码。优化 TextKit 与 SwiftUI 的 CPU 热点后，仍需要更短、更轻量的录制，并用 System Trace 或 SwiftUI Instruments 确定具体等待链。

基于这次真机数据，进一步为表格布局添加 SwiftUI Layout cache，减少在相同宽度反复询问尺寸时对 Grid 和 TextKit 的重复测量。稳定的用户消息按内容进行 Equatable 比较，避免后续 AI 流式更新重复构建已有用户消息；空输入框使用已知单行高度，并避免无变化的 UIKit 属性写入。保留原有文字选取、动态字体和表格横向滚动语义。调整后的构建仍需在同一真实会话复测。

用户滚动期间生成出的分组柱状图也暴露了一个 Swift Charts 问题。Series 的数值 ID 改用分类标识、水平分组及受控 span，并裁剪绘图区，避免重叠和溢出。使用三个城市、三组费用的窄屏图像渲染验证，九根柱子各自占据独立水平区域。[Swift Charts position(by:axis:span:)](https://developer.apple.com/documentation/charts/chartcontent/position%28by%3Aaxis%3Aspan%3A%29)

原始文件：`/tmp/actovia-ios-performance/1.3.0-468-history-scroll-active.trace` 与 `/tmp/actovia-ios-performance/1.3.0-468-streaming-scroll-confirmed.trace`。

代码回归测试：MarkdownKit 215 项、ChatFeature 823 项均通过，完整应用模拟器构建通过。模拟器内实际点击侧边栏 New chat 验证输入框光标与系统键盘自动出现；新建空会话在初始化时直接标记历史已知，避免短暂出现历史骨架屏，旧会话继续异步读取。桌面链接遵循现有 `primary-ink` 色调，设置与 Discover 的国际化渲染测试 55 项通过，`typecheck:web` 通过。
