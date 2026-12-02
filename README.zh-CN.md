<p align="center">
  <img src="docs/images/icon.png" width="128" height="128" alt="CcinnOpenRTB 图标">
</p>

<h1 align="center">CcinnOpenRTB</h1>

<p align="center">
  <b>原生 macOS OpenRTB 广告渲染与监测模拟器。</b><br>
  粘贴一份竞价响应，即可在模拟的手机、折叠屏、平板或电视上看到广告，并在实时网络视图中看到每一个监测请求。除非你明确要求，否则不会发出任何监测请求。
</p>

<p align="center">
  <a href="https://github.com/whiteCcinn/ccinnopenrtb/actions/workflows/ci.yml"><img src="https://github.com/whiteCcinn/ccinnopenrtb/actions/workflows/ci.yml/badge.svg" alt="CI"></a>
  <a href="https://github.com/whiteCcinn/ccinnopenrtb/releases/latest"><img src="https://img.shields.io/github/v/release/whiteCcinn/ccinnopenrtb?sort=semver" alt="最新版本"></a>
  <img src="https://img.shields.io/badge/macOS-14%2B-blue" alt="macOS 14+">
  <img src="https://img.shields.io/badge/OpenRTB-2.x%20%C2%B7%203.0-5b5bd6" alt="OpenRTB 2.x 与 3.0">
  <img src="https://img.shields.io/badge/VAST-2.0%E2%80%934.2-d9480f" alt="VAST 2.0 至 4.2">
  <img src="https://img.shields.io/badge/Swift-6-orange" alt="Swift 6">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-lightgrey" alt="MIT 许可证"></a>
</p>

<p align="center">
  <a href="README.md">English</a> · 简体中文
</p>

<p align="center">
  <img src="docs/images/hero.gif" width="900" alt="模拟 iPhone 上的应用安装插屏广告：点击打开 App Store 页面，Back 返回应用，停靠的 Network 日志实时显示每一个请求">
</p>

## 效果一览

<table>
  <tr>
    <td align="center" width="33%"><img src="docs/images/video.gif" width="200" alt="可跳过的视频：跳过、结束卡片、落地页、返回"><br><sub>可跳过的视频：跳过、结束卡片、落地页、返回</sub></td>
    <td align="center" width="33%"><img src="docs/images/store.gif" width="200" alt="应用安装广告：点击打开 Google Play 页面"><br><sub>应用安装广告：点击打开 Google Play 页面</sub></td>
    <td align="center" width="33%"><img src="docs/images/feed.gif" width="200" alt="信息流中的原生广告，滚动进出可视区域"><br><sub>信息流中的原生广告，滚动进出可视区域</sub></td>
  </tr>
</table>
<table>
  <tr>
    <td align="center" width="50%"><img src="docs/images/fold.gif" width="330" alt="展开折叠屏：广告保持不变，重新排版"><br><sub>展开折叠屏：广告保持不变，重新排版</sub></td>
    <td align="center" width="50%"><img src="docs/images/rotate.gif" width="330" alt="MRAID 插屏广告随设备旋转"><br><sub>MRAID 插屏广告随设备旋转</sub></td>
  </tr>
</table>

| | |
|:---:|:---:|
| <img src="docs/images/explain.png" width="430" alt="这是什么广告？点击标签即可看到解释，以及据以判断的字段"><br><sub>这是什么广告？点击标签即可看到解释，以及据以判断的字段</sub> | <img src="docs/images/assistant.png" width="430" alt="用你自己的 Claude 或 Codex 命令询问这次渲染"><br><sub>用你自己的 Claude 或 Codex 命令询问这次渲染</sub> |
| <img src="docs/images/timeline.png" width="430" alt="日志：触发了什么、何时触发、还有什么没有触发"><br><sub>日志：触发了什么、何时触发、还有什么没有触发</sub> | <img src="docs/images/network.png" width="430" alt="Network 日志：VAST Wrapper 链，所有监测请求只记录、不发送"><br><sub>Network 日志：VAST Wrapper 链，所有监测请求只记录、不发送</sub> |
| <img src="docs/images/light.png" width="430" alt="浅色模式，Network 日志停靠在侧边"><br><sub>浅色模式，Network 日志停靠在侧边</sub> | <img src="docs/images/ctv.png" width="430" alt="在模拟的 Apple TV 4K 上播放包含两个广告的 VAST 4.1 Ad Pod"><br><sub>在模拟的 Apple TV 4K 上播放包含两个广告的 VAST 4.1 Ad Pod</sub> |

视频：[激励视频广告，从第一帧到发放奖励、结束卡片和返回应用（MP4，20 秒）](docs/images/reward.mp4)。

<sub>以上均由应用自身用内置样例生成，脚本为 `scripts/docs-media.sh`。</sub>

## 为什么选择 CcinnOpenRTB？

Exchange、SSP、DSP 和 SDK 工程师总在反复回答同一个问题：*这份竞价响应在设备上到底会渲染成什么样？会触发哪些监测请求？顺序是什么？* 要回答它，通常只能：

- 手工阅读 `adm` 里的内容；
- 把 VAST 粘贴到对 OpenRTB 一无所知的网页校验器里；
- 构建一个真实的 SDK，再把它接到测试 Exchange 上。

CcinnOpenRTB 让你在自己的 Mac 上就能得到答案。粘贴一份 OpenRTB 竞价响应、一段裸 `adm` 或一个 VAST 标签 URL，广告就会像 SDK 或播放器那样渲染在设备框中。每一次竞价成功通知、曝光、可见性事件、VAST 事件、点击和错误都会出现在 Network 窗口中，并带有展开后的宏、时间信息以及触发它的事件。

默认情况下不会发出任何监测请求，离线模式下则什么都不加载，详见[离线、模拟与真实模式](#离线模拟与真实模式)。这是一个原生 SwiftUI/AppKit 应用，没有第三方依赖，不捆绑运行时，也不收集任何数据。

## 离线、模拟与真实模式

每个会话都从**模拟模式**（Simulated）开始。**模拟模式永远不会发出监测请求或通知；但它会从广告素材中的 URL 加载广告内容（VAST、图片、视频），广告服务器能够看到这些请求。选择离线模式（Offline）则什么都不加载。**监测请求永不发出这一点由代码结构本身保证，而不仅仅依靠测试：HTTP 传输层只能凭“发送许可”调用，而模拟模式和离线模式下的监测请求根本拿不到这种许可。（点击跳转的落地链接不是监测请求，但点击服务器会计为一次点击：模拟模式只有在你点击 **Follow redirects…** 并确认这一次点击后才会请求它。当点击在设备上打开应用商店时，会仅凭应用 ID 从商店加载该应用的公开商品页信息，绝不使用点击链接本身。）只有当你确实希望监测请求到达其服务器时，才切换到**真实模式**（Real）。

工具栏显示 **Offline · Simulated · Real**，每一段的提示文字都会说明该模式会加载什么、发出什么。Simulator 菜单中也有同样的选择。窗口会记住离线模式，但永远不会记住真实模式。**Settings ▸ Modes** 中有下表的简要版本。

| | 离线 | 模拟（默认） | 真实 |
|---|---|---|---|
| **监测请求与通知**：竞价成功 `nurl`、计费 `burl`、竞价失败 `lurl`、曝光、可见性、VAST 事件、点击、错误 | 仅记录，**永不发出** | 仅记录，**永不发出** | 使用模拟设备的 User-Agent 发出，并记录状态码、耗时、实际发出的请求头与大小。 |
| **监测请求的重定向** | 不发出任何请求，因此不存在重定向 | 不发出任何请求，因此不存在重定向 | 不会自动跟随。由应用逐跳跟随，每一跳都记录为子条目（最多 10 跳，并检测循环）。 |
| **脚本类监测**：Native `jstracker`、method 为 2 的 `eventtrackers` 与 AdCOM 事件 | 仅记录，不运行 | 仅记录，不运行 | 记录后在各自独立的隐藏 Web 视图中各运行一次；它发起的加载记为它的子条目 |
| **OM 验证脚本**：VAST 的 `omid` 资源、Native event 555（见 [Open Measurement](#open-measurement)） | 仅记录，不加载 | 仅记录，不加载；OM 控制台照样显示它们本会收到的事件 | 各自在独立的隐藏 Web 视图中加载，并带有 OM 服务；它发起的请求记为它的子条目 |
| **HTML 创意自身的网络请求**：脚本、像素、`fetch`、XHR、beacon | 拦截 | 由 WebKit 内容规则列表拦截，无法解除。通过元素（`img`、`script`、`iframe`、`link`、媒体、`object`、`embed`）、`fetch`、XHR、`sendBeacon`、WebSocket 与 WebRTC 发起的加载显示为 `blocked`；来自 CSS（`url()`、字体、`@import`）、`EventSource`、`<a ping>` 与 Worker 的加载同样被拦截，但不产生条目。 | 不拦截 |
| **广告内容**：VAST 标签与 Wrapper 请求、图片、媒体文件、Native `assetsurl`、按引用提供的素材（AdCOM `display.curl`） | **不加载**。记录为 `offline`，广告位上会说明缺少什么 | 从素材中的 URL 加载 | 从素材中的 URL 加载 |
| **由竞价成功通知返回的广告素材**（有 `nurl` 但没有 `adm` 的出价） | 不请求 | 不请求：竞价成功通知本身是监测请求。广告位上会说明原因，切换到真实模式后才会请求 | 使用 `nurl` 的响应体作为广告素材，素材中的 URL 都挂在该请求之下 |
| **`data:` URL 与内置示例媒体**（`ccinn-sample://`） | 在本机解码或生成 | 在本机解码或生成 | 在本机解码或生成 |
| **点击跳转** | 记录为导航；设备上显示它本来会打开的内容（应用、应用商店或应用内浏览器） | 与 Offline 相同；设备上的 **Follow redirects…** 会在确认之后发出这一次点击的链接并跟随重定向；随后 **Show the page…** 在再次确认后展示最终到达的页面 | 同上；另外会**请求设备打开的网页（链接本身或出价中的备用链接）并跟随其 HTTP 重定向**，使用模拟设备的 User-Agent、不带 cookie；设备打开重定向的最终目标（应用商店的链接与应用链接不会被请求）。若最终是普通网页，则**在应用内浏览器中展示该页面**：使用已经收到的响应，页面照常加载它需要的资源；它自己跳转或被轻点后去往的页面仍在浏览器中打开，指向应用商店或应用的链接则在设备上打开。点击服务器会把这次请求计为一次点击。在开启 **Settings ▸ Network ▸ Open click-throughs in browser in Real mode** 时（默认关闭），改由 Mac 用默认 Web 浏览器打开该网页，模拟器不再请求它——即打开网页链接的那个应用，绝不会交给声明了该链接的其他应用。深度链接永远不会在 Mac 上打开。 |
| **点击所打开的应用商店页面的公开信息**（应用名称、图标、截图、评分） | **不加载**。记录为 `offline`，页面显示链接中的信息 | 仅凭应用 ID 请求：`play.google.com/store/apps/details?id=…&hl=en` 或 `itunes.apple.com/lookup?id=…&country=us`，其图片来自 `*.googleusercontent.com` / `*.ggpht.com` 或 `*.mzstatic.com`，使用模拟设备的 User-Agent、不带 cookie。绝不使用点击链接、其 `referrer` 或其他参数（它们可能归因一次安装）；如果应用 ID 由所粘贴请求中的标识符拼成，则完全不请求 | 同左 |
| **你在 [Client](#client-标签页) 标签页中发送的竞价请求** | 记录为 `offline`，**不发出** | 按你输入的内容发往你填写的 URL | 按你输入的内容发往你填写的 URL |
| **[Sync](#sync-标签页) 标签页中的 Cookie 同步运行** | 记录为 `offline`，**不发出** | 带着该窗口内存中的 Cookie 罐发出，跟随每一次重定向 | 带着该窗口内存中的 Cookie 罐发出，跟随每一次重定向 |
| **[Prebid](#prebid-标签页) 标签页中的 Prebid.js 竞价** | 若该版本此前加载过（已缓存），Prebid.js 照常运行；各竞价方的请求记录为 `offline`，**不发出** | 每个版本从 jsDelivr 获取一次 Prebid.js；各竞价方的请求发往其端点，不带 Cookie | 与模拟模式相同 |

- 切换到真实模式时会弹出确认框。它列出所选出价的监测请求主机名（开启 Open Measurement 时也包括其验证脚本的主机），说明哪些请求无法事先列出（脚本类监测、验证脚本、创意自身的脚本），列出本次渲染已经访问过的内容主机，并在本会话中已经发出过同一次竞价的竞价成功、计费或竞价失败通知时给出警告：再次发送可能导致 DSP 重复计数。取消则保持当前模式。
- 该确认只对当前会话有效，并且只针对确定的一个出价、设备与广告位：确认框显示期间只要其中任何一项发生变化，就会重新询问。
- 离开真实模式、重新渲染、**Reset** 和 **Lose** 都会立即生效：正在进行的监测请求会被取消（已在传输中的那一跳记为已取消，尚未发出的记为未发送），所有真实模式下的 Web 视图（脚本类监测、OM 验证脚本、HTML 或 iframe 伴随广告）都会停止，仍在真实模式下准备中的渲染也会停止，因此之后的 Wrapper 请求不会带着真实模式的取值发出。
- 再次渲染同一个出价就是重放它的竞价：第一次之后的每一次播放都会在生命周期日志以及它引起的每条 Network 记录的来源中编号为 **replay N**（`bid 1.1 · replay 2 › nurl`）。在真实模式下，重放会再次发出该竞价的通知。
- **在你确认进入真实模式之前，粘贴的竞价请求中的个人数据不会离开你的 Mac。** 在模拟模式和离线模式下，任何由它派生的数据都不会离开本机（你自己在 Client 标签页中发送的竞价请求会按你输入的内容发往你填写的 URL；离线模式下不发出任何请求）：播放器请求 VAST 标签或 Wrapper 时，`[IFA]`、`[IFATYPE]`、`[DEVICEIP]`、`[LATLONG]`、`[GDPRCONSENT]`、`[GPPSTRING]` 与 `[GPPSECTIONID]` 一律以 `-1` 发出，`[DEVICEUA]` 则使用模拟设备的 User-Agent。描述发布方环境的宏（`[LIMITADTRACKING]`、`[DOMAIN]`、`[PAGEURL]`、`[APPBUNDLE]`、`[TRANSACTIONID]`）仍会用竞价请求中的值填充：它们描述的是广告位，而不是用户。真实模式会像真实设备一样，用粘贴的竞价请求中的值填充所有宏，包括设备标识符、位置与同意字符串；请只在测试请求或已获同意的情况下使用。
- 每个监测请求与内容请求都带有模拟设备的 User-Agent 和显式的 `Accept-Language`，不带 Cookie 和凭据；身份验证质询一律拒绝。视频和音频由应用自己请求，绝不经由媒体播放器自身的网络功能。
- 当前模式显示在工具栏上，也显示在 Network 窗口的每一条记录上。
- CTV 设备在任何模式下都不会跳转。
- Native 1.2 的 `dcourl`（动态创意，规范中仍为 beta）只会被记录为不支持，永远不会被请求。
- 除上述请求外，唯一会离开你的 Mac 的只有每天一次、向 GitHub 发起的更新检查，并且可以关闭。
- Client 标签页发出的竞价请求不是监测请求：离开真实模式、重新渲染、**Reset** 和 **Lose** 都不会取消它；切换到离线模式以及在 Network 窗口中 **Clear** 会取消它。

> [!WARNING]
> 真实模式发出的是真实的监测请求。对接收方服务器而言，它们看起来就像来自所模拟设备的流量，因此可能会抬高线上广告活动的数据。请只对自己的测试端点使用真实模式，或事先征得监测链接所有者的同意。

## 功能特性

- **像 Postman 一样发送竞价请求**：[Client](#client-标签页) 标签页把你输入的请求发往一个端点，展示响应，并按请求与响应所对应的格式和广告位在设备上渲染。可以把请求连同响应一起保存，日后再打开。
- **运行官方 Prebid.js**：[Prebid](#prebid-标签页) 标签页在发布方页面上托管任意 Prebid.js 版本，呈现方式与设备浏览器一致，并加载你选择的竞价适配器：它们的请求经由窗口的网络关口发往真实端点，返回的出价在设备上渲染。
- **调试 Cookie 映射**：[Sync](#sync-标签页) 标签页按设备浏览器的方式运行用户同步链路——iPhone 上的 WebKit 拦截第三方 Cookie，Chrome 需要 `SameSite=None; Secure`——并展示每一跳的 Cookie、传递的 id 以及未替换的占位符。
- **编程助手与模拟器协作**：拥有你 ADX 代码的 Claude Code 或 Codex 通过 MCP 读取一次渲染的证据——时间线、每个监测链接及其能否上报、设备实际收到的标记——你也可以在应用里向它提问。见[与你的编程助手协作](#与你的编程助手协作)。
- **粘贴 Exchange 返回的任何内容**：OpenRTB 2.x 或 3.0 竞价响应、裸 `adm`（HTML、Native JSON 或 VAST XML），或 VAST 标签 URL。输入类型与版本会被自动识别。解析是宽松的：类型错误会成为校验问题，未知字段会被保留。无出价响应会显示 "No bid"，并给出 `nbr` 原因。从 JSON 字符串里复制出来的标记或响应（日志行、`adm` 字段值：`<VAST version=\"3.0\">`、Go 输出的 `\u003cVAST…`）会先反转义再读取，Issues 列表会注明这一点。可以粘贴，也可以打开文件（**File ▸ Open…**，⌘O）或把文件拖到 Response、Request 编辑器上：JSON、XML、HTML 或文本文件，最大 10 MB。编辑器为空时会提供粘贴、打开和三个示例。
- **无论粘贴了什么，都告诉你怎么继续**：不会替你修改、选择或渲染任何东西，只说明哪里有问题、可以怎么做。
  - 无法解析的 JSON 会说明位置和原因——"line 3, column 54: expected `,` or `}` after the value, found `https`; a `"` inside the string before it must be written `\"`"——点击即可把光标移到那里。宽松解析器会放过的尾随逗号会报告为警告。
  - 包在其他内容里的竞价响应——外层封装（`{"data":{…}}`）、数组、存放 JSON 的字符串、日志行——会被找到并供你选择：**Use the response found at /data**。Issues 会记录这一选择，其中的路径会指向你粘贴的文本；一旦编辑文本，该选择即失效。单独的一个出价、`seatbid` 的一个成员、与其他字段放在一起的 VAST 或 Native，以及填错栏位的竞价请求也会这样提供。
  - 标记明显是 VAST、Native 或 HTML，而 `mtype`、曝光位或 AdCOM 媒体类型却另有说法时，仍按出价所说的方式渲染，旁边提供 **Render as VAST**：只对该出价和这份输入有效，凡显示该出价的地方都会标明已被覆盖。
- **格式化任意标记**：Response、Request 和 Client 编辑器中的 **Format**（⇧⌘F）可以格式化 JSON（OpenRTB、Native）、VAST XML 和 Banner HTML；从 JSON 字符串里复制出来的文本会先反转义（转义了两次也可以）。格式化只改动空白：
  - JSON 保留键的顺序、数字写法和转义。
  - VAST 每个元素占一行；元素的文本和 CDATA（URL、宏）保持原样，因此每个取值都不变。
  - HTML 只在浏览器按默认样式会忽略空白的位置换行——块级元素与 `<br>` 前后、`<head>` 中、一行的第一个内容之前——所以 `<a><img><img></a>` 这样的行内片段会留在同一行，创意的渲染效果与之前一致。`script`（包括旧式的 `<!-- document.write('<script…></script>') -->`）、`style`、`textarea` 和 `pre` 保持原样；元素自身的 `style` 会被考虑（`display: inline…` 或 `none`、`white-space: pre…`），不渲染的元素（`hidden`、`template`、未打开的 `dialog`）不会引入换行。缩进最多加深到 32 层。（如果样式表规则把 `div` 设为 inline-block，新加的换行仍可能显示为一个空格；⌘Z 可以撤销 Format。）

  检查器的 **Markup** 视图会格式化显示所选出价的标记；替换 Exchange 宏之后设备实际收到的版本也可以查看，并可 **Copy**。Network 窗口和 Client 标签页也会格式化显示 JSON、XML 与 HTML 的请求体和响应体。
- **也模拟 Exchange 的那一部分**：和 Exchange 一样（OpenRTB 2.6 §4.4），模拟器会在设备拿到出价的内嵌 `adm`（HTML、Native JSON 或 VAST XML）之前，替换其中的 `${AUCTION_*}` / `${OPENRTB_*}` 宏；VAST 的 `[MACROS]` 留给播放器，在每个监测请求触发时才填充。DSP 在竞价成功后返回的素材（`nurl` 响应、`display.curl`）按原样使用。
- **选择出价**：所有 seat 下的全部出价按曝光位分组、按响应中的顺序列出：价格、格式、尺寸、seat，以及表示其最严重问题的圆点。也可以同时粘贴竞价请求，用来解析 Native 资源类型、曝光位尺寸与广告位，以及请求侧的宏。出价对应的曝光位决定广告单元：`imp.rwdd`（或 `imp.ext.is_rewarded_inventory`、`imp.ext.prebid.is_rewarded_inventory`；AdCOM `placement.reward`）表示激励，`imp.instl` 或 `video.plcmt` 为 3（AdCOM `display.instl`）表示插屏。
- **说明这是哪种广告，并讲解它**：设备名称旁的标签会说出设备上的广告类型——"Rewarded video"、"Interstitial, HTML rich media (MRAID 3)"、"CTV instream pod of 2"——并随每次渲染更新。点击它可以查看针对这一条广告的讲解；固定后会一直打开。无出价、竞价失败以及无法展示的出价也用同样的方式讲解。
  - **How you can tell（如何判断）**：每个事实都给出它在所粘贴 JSON 或标记中的确切路径与取值（`imp[0].rwdd = 1`、`<VAST version="4.2">`）；没有任何内容说明、因而只是假设的部分会单独列出。
  - **What happens on the phone（手机上会发生什么）**：三到五步，使用这条广告自己的数字——5 秒后可跳过、15 秒时发放奖励、结束卡片、在这台设备上点击会打开什么。
  - **When money changes hands（何时计费）**：价格、竞价成功通知、`burl`、曝光与可见曝光，与监测计划实际触发的一致；规范交由 Exchange 决定的地方会明确提示。
  - **Words to know（术语）**：只列出这条广告用到的术语，并注明其在规范中的位置。
- **像设备一样渲染**
  - HTML 与富媒体运行在带 MRAID 3.0 桥接的沙盒 Web 视图中。桥接调用都会被记录；点击和导航只会被记录，不会离开模拟器。`setOrientationProperties` 会为插屏广告旋转应用，`expand` 会铺满模拟屏幕，`resize` 会在应用之上按广告要求的位置绘制。旋转、折叠或跨屏时创意会继续运行：页面随之调整尺寸，MRAID 触发 `sizeChange`。页面看到的是模拟设备而不是 Mac：`screen`、`devicePixelRatio`、`navigator.platform`、语言、Android 上 Chrome 的 `userAgentData`，以及屏幕方向和 `orientationchange`（iOS 始终报告竖直时的屏幕尺寸，Android 会随之旋转）。
  - 像在设备上一样触摸。在手机、折叠屏和平板上，鼠标就是 HTML 创意和 HTML 伴随广告的一根手指，每个 frame 都是如此：它们能看到 `TouchEvent`、`ontouchstart`、值为 5 的 `navigator.maxTouchPoints`，`matchMedia('(pointer: coarse)')` 与 `(hover: none)` 也会给出手机上的结果，因此会走移动端的逻辑。
    - 点击就是轻点：按手机上的顺序依次收到 `pointerdown`（`pointerType: "touch"`）、`touchstart`、`pointerup`、`touchend`，然后是 `mousemove`、`mousedown`、`mouseup` 和 click。创意如果取消了这次轻点（在 `touchstart` 或 `touchend` 中调用 `preventDefault()`），就和手机上一样不会收到 click。如果 `touchend` 把手指下方的元素隐藏了，click 会落到此时手指下方的元素上，因此下层链接被意外点击跳转的问题会像在手机上一样暴露出来。
    - 拖动就是滑动：`touchmove` 事件发给手指按下时所在的元素，不会产生 click。它会滚动手指本来会滚动的内容（`overflow` 轮播、长页面；遵守 CSS `touch-action`），除非创意取消了它；松手后会带着惯性滑动，并停在轮播的 scroll-snap 吸附点上。
    - 没有悬停、文本选择和拖放。创意自己派发的事件不受影响。
    - 每个手势都会在日志中记录一行，例如 "Tap at 120, 340"、"Swipe left 180 pt in 220 ms"，并说明创意如何处理了它。在滑动手指抬起时打开的落地页算作一次点击，不论这次滑动持续了多久。
    - 未模拟：双指手势、长按，以及样式表中的 CSS `@media (hover)` / `:hover` 规则（它们看到的仍是 Mac 的鼠标）。合成的事件 `isTrusted` 为 `false`；click 是真实的那一个。滚轮和触控板仍然像以前一样滚动信息流，右键仍然提供 Inspect Element。
  - 点击跳转会打开设备本来会打开的内容，覆盖在发布者应用之上，从而可以看到跳转到广告主应用的过程：
    - 深度链接（`lazada://product/123`）会打开对应的应用，并显示该链接、它的路由和参数。设备下方的 **Device** 菜单用来选择深度链接对应的应用是否已安装；未安装时会打开出价中的备用链接（Native `link.fallback`、AdCOM `urlfb`），如果没有可打开的内容，设备会说明原因。
    - Android 的 `intent://…#Intent;scheme=…;package=…;end` 链接在应用已安装时打开应用（由 `package`、`component` 或 `scheme` 指定），否则打开其 `S.browser_fallback_url`，再否则打开出价中的备用链接，最后才打开该包名在 Google Play 的页面；`scheme=https` 是普通网页，iOS 无法打开这类链接。`javascript:`、`about:` 和 `data:` 链接不会打开任何内容，`mraid.playVideo` 由 SDK 自带的播放器播放，不算跳转。
    - App Store 链接（`apps.apple.com/…/id…`、`itms-apps:`）在 iOS 上打开 App Store 页面，Google Play 链接（`play.google.com/store/apps/details?id=…`、`market:`）在 Android 上打开 Google Play；在另一个平台上它们是普通网页，或者没有任何应用能打开。
    - 商店页面的外观与真实商店一致：Android 上是 Google Play 应用（图标、标题、开发者、"Contains ads"、评分、下载量、年龄分级、**Install**、截图、"About this app"），iOS 上是 App Store（图标、名称、**GET** 或价格、评分数、年龄、类别、大小、截图、描述；SDK 弹出的页面带 **Done**，由 `itms-apps:` 打开 App Store 应用时带有它的标签栏），支持浅色与深色，以及手机、折叠屏和平板。内容来自该应用的公开商品页，仅凭应用 ID 加载，并在你的 Mac 上解析；商品页没有的信息不会显示。页面末尾的 **Link details** 给出点击自身的链接及其解码后的参数（`referrer`）。离线时或加载失败时，页面会说明原因，并显示链接中的信息。商品页请求是该点击在 Network 中条目的子条目（"store listing"），图片是商品页请求的子条目；返回、Render、Reset 或另一次点击会取消它们，会话会记住最近的几个应用。应用安装示例的商品页内置在应用中：任何模式下都会显示，且不发出任何请求。Install 与 GET 不做任何事。
    - 网页在应用内浏览器（SFSafariViewController、Chrome Custom Tab）中打开，显示 URL 及其参数；模拟模式下不加载页面本身。真实模式下——或在模拟模式下点击浏览器中的 **Follow redirects…**（发出这一次点击之前会先确认，并且不带所粘贴请求中的标识符）——浏览器会跟随该网页的重定向：HTTP 重定向（最多 10 次），以及页面自身的跳转（脚本、`<meta>` 刷新、`Refresh` 响应头；最多 5 个页面）。页面自身的跳转通过在一个无法访问任何网络的隔离 Web 视图中运行已收到的 HTML（最多 5 秒）得到，同一次点击不会重复请求同一个 URL：重定向到 Google Play 的点击服务器在 Android 上会打开 Google Play，以深度链接结尾的会打开对应应用，**以普通网页结尾的会像手机上一样在浏览器中展示该页面**（真实模式；模拟模式下需点击 **Show the page…** 并确认）。页面使用重定向链已经收到的响应绘制，不会再次请求；它会加载自己的脚本和图片并运行，使用模拟设备的 User-Agent、屏幕与触控、不带 cookie；它自己跳转（最多 20 次）或被轻点后去往的页面仍留在浏览器中，到达的应用商店、应用或系统链接则在设备上打开且不会被请求。它的每一次加载都是该点击在 Network 中条目的子条目（来源 `landing page`）。否则浏览器显示最后的 URL 及其 HTTP 状态码，或停止的原因。每一跳都是该点击在 Network 中条目的子条目；返回、Render、Reset、Lose、Offline 以及离开真实模式都会立即停止跟随。Universal Links 与 App Links 按网页打开：模拟器无法知道某个应用声明了哪些域名。`tel:`、`sms:` 和 `mailto:` 分别打开电话、信息和邮件。
    - 跳转到其他应用后，iOS 会在状态栏显示 "◀ The Daily Brief"，Android 则提供返回按钮；应用内浏览器和应用商店页面带有 Done 或关闭按钮。在发布者应用被覆盖期间，广告不在视野内：可见性计时停止、MRAID 曝光为 0、视频暂停（全屏视频也一样），直到返回为止，随后继续播放。创意页面会变为隐藏（`visibilitychange`），其媒体也会停住。
    - **Device** 菜单还可以摇一摇（`devicemotion`，用于摇一摇跳转的广告）、回到主屏幕、锁定设备或接入来电；广告随之进入后台，返回时的行为与点击跳转后一致。
    - 该点击在 Network 中的条目以及生命周期日志会说明打开了什么、原因是什么（例如 "Deep link: no installed app opens lazada: links → Fallback https://…: Opens in the in-app browser"）。
  - Open Measurement：像装有 OM SDK 的应用那样运行，验证脚本会被加载并收到会话的事件。详见 [Open Measurement](#open-measurement)。
  - 图片横幅（OpenRTB 3.0 `display.banner`）。
  - Native 1.0、1.1、1.2，提供信息流、内容流和应用安装三种布局，支持隐私链接与按资源的点击。
  - VAST 视频与音频：跳过（来自 `skipoffset`，没有时采用请求中的 `video.skip` / `skipmin` / `skipafter`）、静音、暂停、倒计时、点击跳转（轻点视频画面或 **Learn more**，从该广告的第一帧起有效，播放结束后停留的最后一帧上同样有效）、进度条、全屏时作为结束卡片展示的伴随广告（选择与屏幕形状相符的一个并铺满屏幕；`renderingMode` 为 `concurrent` 的伴随广告改为在视频播放时展示）、AdChoices 等行业图标、按 `sequence` 顺序播放的 Ad Pod，以及最多 5 层的 Wrapper 链。必需的伴随广告（`CompanionAds@required`）无法展示时（CTV 上一个都无法展示），该广告不会播放（错误 602）；Wrapper 的 `BlockedAdCategories` 会拒绝类别匹配的广告（错误 205）。
  - 广告位：内嵌横幅、信息流、插屏、激励视频，以及 CTV 贴片（instream）。出价会自动选择合适的广告位（优先采用竞价请求中的激励或插屏曝光位，其次是 `video.plcmt` / `placement`；320×480 的出价为插屏、Native 为信息流、视频为全屏，页面内视频或不大于 300×250 的视频除外；CTV 设备为贴片），也可以手动更改。全屏广告带有关闭按钮，点击区域在 Apple 设备上至少 44 pt、在 Android 设备上至少 50 pt：展示类广告 5 秒后出现，不可跳过的视频在播放结束后出现，结束卡片在 3 秒后出现。关闭广告后回到发布者应用。广告被覆盖期间，这些计时都会停住。
  - 激励视频：显示距离奖励的倒计时；视频播放结束（展示类广告为在屏 15 秒）后显示 "Reward granted"；5 秒后出现关闭按钮，在放弃奖励之前会用对应平台样式的对话框确认。
  - CTV：全屏播放 Ad Pod（"Ad 1 of 2"），用方向键、Return、Escape 和空格进行遥控器式焦点操作，不支持点击跳转。
- **设备**：共 28 款（默认 iPhone 18 Pro）：从 SE 到 18 Pro Max 的 iPhone、Android 手机、包括 iPhone Duo 在内的折叠屏（折叠或展开）、Surface Duo（单屏或跨越铰链）、iPad，以及四个 CTV 平台，支持竖屏和横屏，每款设备都有各自的系统界面与模拟应用。详见[设备](#设备)。
- **在正确的时机触发监测**：监测请求会在真实 SDK 或播放器触发它的时刻触发，OpenRTB、AdCOM 与 VAST 宏都会被展开，未知的宏会被报告。**Viewability** 滑块可以把广告滚入或滚出视野，并据此执行 MRC 规则：展示类广告 50% 可见持续 1 秒，视频广告 50% 可见持续 2 秒。**Fire** 按钮可以手动触发事件。详见[监测与宏](#监测与宏)。
- **Network 日志**：以列表、关系树和瀑布图实时展示每一个请求，提供详情、筛选、HAR 导出和复制为 curl——可以停靠在广告下方或旁边，也可以放在始终置顶的独立窗口中。详见 [Network 窗口](#network-窗口)。
- **每一次播放的时间线**：**Log** 标签页回答广告发生了什么、为什么、发出了什么、还有什么没有发生；每一次播放一个小节（"Replay 1 · Pixel 8 · Interstitial · Simulated"）：
  - 每一行都有距渲染的时间、事件、原因（"first frame"、"50 % in view for 1 s"、"the in-app browser covers the app"、"the user"）以及它产生的请求。展开后是每个请求：模板 → 实际值、原样保留的宏、"recorded, not sent" 或 HTTP 状态，以及打开 Network 日志的按钮。原因总是排在它引起的结果之前。
  - 渲染失败或等待时用一行说明：无出价、没有标记、标记无法加载、win notice 需要真实模式、Native 无法读取、VAST 没有可播放的广告、图片或创意无法加载。
  - **Not yet** 列出广告还能产生的事件及其时机（"at 7.5 s of 15 s"、"after 1 s with 50 % in view"），以及每个事件会发出的请求。被阻碍的事件会说明原因（可见 30 %、已暂停、被 Google Play 覆盖、win notice 需要真实模式）；**Not applicable** 说明其余事件为什么在这里不会发生（没有监测链接、不可跳过、CTV 播放器不支持点击跳转）。尚未发生的事件绝不会被称为失败。
  - 模式与设备的变化显示为分隔线。可以显示全部、只显示产生了监测请求的行，或只显示问题；可按事件、URL 或来源搜索；可复制一行、一次播放或整条时间线的文本。日志保留最新的 500 行，并说明丢弃了多少行。
- **录制并分享**：缩放菜单旁的 ● 按钮（**⌥⌘R**）录制模拟设备——设备上显示什么就录什么，包括 HTML 创意和视频——保存为带广告声音的 H.264 MP4，每秒 30 或 60 帧：
  - 随时开始和停止；也可以在按钮旁的菜单中选择 **Record a Render**：自动渲染，并在广告关闭或视频播放结束后稍等片刻停止（横幅或 Native 广告：15 秒没有触摸后停止）。设备旋转、缩放或滚动时录制会跟随；默认 2 分钟后停止，可自行选择（最长 10 分钟）；设备上被触摸的位置会显示为柔和的圆圈。
  - 录完后会循环播放预览：可以裁剪开头和结尾，然后 **Save…**、**Copy**、**Share…**、在访达中显示，或 **Export GIF**（每秒 12 帧，最宽 480 像素，最长 20 秒，并显示文件大小）。**Copy Screenshot**（⌥⌘C）和 **Save Screenshot…** 得到设备的 2× PNG 截图。设备周围可以是画布、白色或黑色。
  - **Save Report…** 会生成一个可以直接发给别人的 HTML 页面：设备画面、环境设置、这是哪种广告、带有每个请求的时间线、哪些事件没有发生及原因、问题与请求列表。它不运行脚本、不加载任何内容；除非勾选选项，所粘贴竞价请求中的标识符（设备、用户、地址、位置、授权字符串）都会被替换。
  - 不需要、也不会请求屏幕录制权限：macOS 允许应用截取自己的窗口（macOS 14.4 及以上；更早的系统仍可截图）。录制期间 macOS 会在标题栏显示共享标记。不会上传任何内容：录制文件在保存之前只放在临时文件夹中，退出应用时删除。
- **规范校验**：检查器会按识别出的 OpenRTB、Native 和 VAST 版本检查响应：必填字段、类型错误、无效 URL、竞价请求要求安全创意时的非 HTTPS 监测链接、被 DSP 转义了两次的 `adm`（`openrtb.bid.adm.escaped`；设备无法读取，因此按收到的原样渲染）、缺少可播放的媒体文件、Wrapper 层数，以及属于其他版本的字段。每个问题都有严重级别、代码、说明和位置（JSON 指针或 VAST 元素路径）；点击即可在编辑器中显示该位置，转义的 JSON 和内嵌的 VAST 中也可以；有多个出价时，**This Bid** 只显示与所选出价有关的问题。
- **Exchange 会保留这个出价吗？** 在响应旁边粘贴竞价请求后，每个出价都会像在 Exchange 自身的竞拍与创意规则中那样，与请求的要求逐项核对：
  - 竞拍：`bseat` / `wseat`、`bidfloor` 与 `bidfloorcur`、deal（底价、seat、广告主，以及私有竞拍不接受的出价）、`cur`、未知的曝光位、同一曝光位的多个出价。
  - 广告主：`bcat` / `acat` 与 `cattax`、`badv`（一个条目包含其子域名）、`bapp`、`battr`、`wlang`。
  - 展示广告：`w` / `h` / `format`（包括比例与旧的范围写法）、`mimes`、`api`（不支持 MRAID 处出现 MRAID 创意）、`expdir`、`secure` 为 1 时的明文 HTTP。
  - 视频与音频（VAST 解析之后）：`protocols`、`mimes`、`minduration` / `maxduration` / `maxextended` / `rqddurs`、`linearity`、`skip`、VPAID 与 Open Measurement、码率、`delivery`、播放器形状、伴随广告、Ad Pod（`maxseq`、`poddur`、`mincpmpersec`、`slotinpod`）。
  - Native：在必需资源和长度之外，还检查图片尺寸、事件监测、`privacy`、`assetsurl` / `dcourl`。DSA：`regs.ext.dsa`（或 `regs.dsa`）与出价的 `ext.dsa`。OpenRTB 3.0 与 AdCOM 有相应字段时，规则相同。

  警告表示 Exchange 会因此丢弃该出价，提示表示值得看一眼；每一条都会写明请求一侧的位置（`/imp/0/bidfloor`），请求没有说明的就不作判断。结论显示在问题列表顶部，并给出 Exchange 会使用的 loss reason；**Copy** 会连同全部原因一起复制。Exchange 还有请求中没有写明的自有规则。
- **检查器中的扩展与 DSA**：`bid.ext`、`seatbid.ext` 与请求的 `imp.ext` 以折叠的大纲显示，双方的 DSA 信息以文字说明，并可搜索整个大纲。
- **打开就能看到重点的检查器**：所选出价以大纲呈现，默认展开出价的字段及其监测链接：竞价通知、AdCOM 事件、Native 监测，以及 VAST 的每一条展示、事件、点击、错误与验证监测（首次渲染之前也有）。设备上正在播放时，每条监测都会说明结果（"recorded"、"sent"、"failed"、"not fired"），折叠的行说明其中有多少条已触发，顶部一行显示总数。你展开或折叠的内容对下一个出价同样有效。方向键移动、展开与折叠，Return 切换，⌘C 复制取值。
- **会说明自己在等什么的广告位**：没有广告时，广告位是一张不透明的卡片，在浅色与深色外观、所有设备上都清晰可读：点击空闲的广告位即可渲染所选出价（或按 ⌘R），失败或竞价失败的广告位可以重新渲染。素材需要胜出通知才能取得的广告位提供 **Switch to Real…**，它只会打开确认窗口；真实模式下，按钮会写明它将发出监测请求。
- **向 AI 提问**：[Assistant](#assistantai-助手) 用你自己的 Claude 或 Codex 命令回答哪里出了问题、是否有自动点击或跳转、可能由谁付费；广告被当作不可信数据，命令没有任何工具，请求中的标识符默认脱敏。
- **离线可用的示例**：内置示例覆盖所有支持的格式和版本：HTML 与 MRAID（其中一个自带 OM 验证脚本，会把会话发给它的内容直接显示在广告上；另有一个为虚构游戏制作的应用安装广告）、Native 1.0–1.2、VAST 2.0–4.2（包括 Wrapper 链、CTV Ad Pod 和音频广告）、OpenRTB 3.0，以及无出价响应。声明支持 OMID（API 框架 7）的请求会在 `source.ext.omidpn` / `omidpv` 中写明集成方。示例媒体在首次使用时于本机生成，并缓存在 `~/Library/Caches` 下：一段带时间码的 15 秒 1280×720 H.264 MP4、一段 15 秒 AAC 提示音，以及若干 PNG 图片。
  - **App install, MRAID interstitial to the store**（`ortb26-app-install`）无需任何网络即可走完从广告到应用商店再返回的全过程：它的 Install 按钮在 Android 上打开 Google Play、在 iOS 上打开 App Store 中该游戏的页面，图标、评分、描述和截图齐全，在任何模式下都如此，离线模式也一样。商品页信息内置在应用中，图片在本机绘制（在 Network 中是该点击下的本地条目）：两个应用 ID 都不可能属于真实应用，因此不会向任何商店发出请求。

## Client 标签页

每个窗口右侧面板中的请求编辑器，用来向 Exchange、SSP 或 DSP 的端点发送竞价请求，并在设备上查看返回的结果。

- **编写**：方法（**POST**；端点通过 URL 接收查询时用 **GET**）、端点 URL、请求头，以及你输入的请求体。新请求默认带有 `Content-Type: application/json` 与 `x-openrtb-version: 2.6`；可以停用、修改这些请求头或添加自己的请求头。**Format**（⇧⌘F）格式化请求体（JSON、XML 或 HTML），不改变键的顺序；从 JSON 字符串里复制出来的请求体会先反转义。
- **发送**（⌘↩）会发出真实请求，模拟模式下也是如此：URL 下方的一行写明请求发往哪个主机，离线模式下则说明不会发出。请求经由该窗口的网络关口发出，带有模拟设备的 User-Agent（除非另选设备，否则为 iPhone 18 Pro）和显式的 `Accept-Language`，除非你自己设置了这些请求头。端点可以是 `http://`，也可以是 `https://`。**Cancel**（⌘.）可以中止。无法发送的请求会说明原因：URL 不是 http(s)、请求头名称不是合法 token、取值中含有换行、同一请求头设置了两次。请求体不是 JSON 时仍按原样发送，并给出警告。
- **响应**：状态码、耗时、大小、响应头，以及响应体（JSON、XML（例如 VAST 应答）与 HTML 会被格式化）。任何状态码都会展示，包括错误响应的响应体。
- **在设备上展示**：带响应体的 2xx 响应会填入 **Response** 编辑器，请求填入 **Request** 编辑器，因此模拟器会根据两者确定出价格式（`mtype`、曝光位的媒体类型、素材本身），并根据请求确定广告位（激励、插屏、信息流……）。模拟模式与离线模式下会立即渲染；真实模式下只填入编辑器，设备等待你点击 **Render**，因为渲染会发出该出价的监测请求。204 或空响应体表示无出价，模拟器保持不变。标签页会显示模拟器的识别结果，例如 "OpenRTB 2.6 · 1 bid · Video · Rewarded · iPhone 18 Pro"。
- **保存的请求**：**Save**（⌘S）会保存请求及其最近一次响应和发送时使用的设备；**Saved** 在每个窗口中列出它们（最新的在前，可搜索）。打开后可以再次发送，或者在其设备上 **Render** 保存的响应而不发出任何请求。可以在列表中复制或删除。单击打开请求；⌘-单击和 ⇧-单击可以选择多个（之后可用 **Select All** 或 ⌘A 全选），页脚的 **Delete…**、右键菜单或 Delete 键在确认一次后将它们一起删除——只删除当前搜索列出的请求，绝不会删除被搜索隐藏的请求。可以用**分组**整理它们：右键 › **Move to Group**（选中多个时也可用页脚的 **Move to**）把请求放入已有分组或 **New Group…**；每个分组是一个可折叠的区段（折叠状态会被记住），其 ⋯ 菜单中有 **Select All in Group**、**Rename Group…** 和 **Remove Group…**——移除分组不会删除其中的请求。每个请求最多属于一个分组；分组名不区分大小写（“G24”和“g24”是同一个分组）；搜索也会匹配分组名；Save、Save as New、Duplicate、导出和导入都会保留分组。每个请求是 `~/Library/Application Support/CcinnOpenRTB/Requests/` 下的一个 JSON 文件，只有你的账户可以读取；其中包含你的请求头（包括凭据）以及请求中的个人数据。
- **迁移到另一台 Mac**：**Export All…**（在 **Saved** 中，或 ⋯ 菜单中）会把所有保存的请求及其最近一次响应写入一个 JSON 文件；在另一台 Mac 上用 **Import…** 一次导入全部内容。按 id 合并：只有更新的副本才会替换已有的请求，因此重复导入不会改变任何内容。损坏的条目会被跳过并计数，绝不会导致失败。导出文件包含你的请求头（包括凭据）以及请求中的个人数据，写入后只有你的账户可以读取：请妥善保管。
- **Copy as curl**（⋯ 菜单中）复制的正是 Send 会发出的内容（请求设置为跟随所有重定向时带有 `--location --max-redirs 10`）。
- **重定向**：每个请求都有自己的设置，位于 **Body** 与 **Headers** 旁边（新请求的默认值在 Settings ▸ Network ▸ Client 中设置）：
  - **Follow redirects within the origin**（默认）：跟随端点同一协议、主机与端口内的重定向；跳到其他地方（其他主机、协议或端口，包括 http↔https）的重定向就是响应，因此你输入的任何内容——例如 `X-Api-Key` 这类自定义凭据、请求中的个人数据——都不会发往你没有指定的地址。**Follow to ‹host› and Send** 按钮会以“跟随所有重定向”的方式重新发送同一个请求，仅对这一次发送生效（请求本身的设置不变），并直接打开链路视图；只有在请求未被修改、且继续跟随能走得更远时才会出现。
  - **Follow all redirects**：与 `curl -L` 一样跟随每一跳，最多 10 跳，并检测循环。跳到其他源时不携带 `Authorization`、`Proxy-Authorization` 与 `Cookie`；你的其他请求头，以及 307、308 时的 POST 与请求体会一并发出。降级到 http 的跳转会被跟随并标出。
  - **Don't follow redirects**：第一个 3xx 就是响应。

  每一跳中，307 与 308 会重复方法与请求体；303（以及 POST 之后的 301 或 302）改为不带请求体的 GET。
- **重定向链路**：响应的 **Redirects** 标签页按顺序列出链路中的每个请求：方法、URL、状态码、指向的 `Location`、耗时、携带的请求体、途中的变化（方法、请求体、未携带的请求头、降级到 http），以及链路结束的原因（未跟随、循环、超过 10 跳）。循环、跳数过多或目标不是 http(s) 都是可以检查的响应，而不是错误。该请求在 Network 窗口中是一条 **Bid request** 记录，每一跳都是带有相同说明的子条目。

## Sync 标签页

按设备浏览器的方式运行 Cookie 映射（用户同步）：SSP 的同步端点重定向到合作方的像素，合作方带着自己的用户 id 重定向回 SSP 的 `setuid` URL，双方各自保存一个 Cookie。匹配率下降时并不会报错——这个标签页告诉你原因。

- 在一个**页面**（发布方 URL：它的站点决定哪些 Cookie 属于第三方，它的源作为 `Referer`）上 **Run**（⌘↩）一个起始 URL——SSP 的同步端点或合作方的像素。请求以图片像素的方式发出，跟随每一次重定向，并在每一跳之前读取、之后写入该窗口的 **Cookie 罐**。URL 下方的一行说明在当前模式下请求发往哪里。
- **浏览器**跟随所模拟的设备（iPhone 与 iPad 上为 Safari，Android 上为 Chrome，CTV 上为电视应用），也可以手动选择；它同时决定第三方 Cookie 策略*以及*合作方看到的 User-Agent：
  - **Safari** 与 **iOS app web view**——WebKit 拦截第三方 Cookie：在 Chrome 中能成功的同一条链路在这里什么也存不下，标签页会说明这一点。
  - **Chrome on Android**——需要 `SameSite=None; Secure`，没有 `SameSite` 的 Cookie 视为 Lax（跨站时既不保存也不发送），`Partitioned` Cookie（CHIPS）按顶级站点分区保存。
  - **Android app WebView**——除非应用开启 `acceptThirdPartyCookies`，否则第三方 Cookie 处于关闭状态。
  - **Firefox**——全面 Cookie 保护：按顶级站点分区保存；第一方设置的 Cookie 不可见。
  - **TV app**——没有与网页共享的浏览器 Cookie 罐。

  一个 Cookie 罐只属于一个浏览器：切换浏览器会从空罐开始。
- 起始 URL 中的**同意宏**会用你提供的值填充：`${GDPR}`、`${GDPR_CONSENT_<id>}`、`${GDPR_PD}`、`${ADDTL_CONSENT}`、`${US_PRIVACY}`、`${GPP_STRING_<id>}`、`${GPP_SID}`（IAB TCF“基于 URL 的服务”宏与 GPP URL 宏，经 URL 编码）。
- **每一跳**都会显示发送了哪些 Cookie、哪些没有发送及原因（跨站请求上的 `SameSite=Lax`、第三方被拦截、http 上的 `Secure`、属于其他站点），以及每个 `Set-Cookie` 的结果：连同属性一起保存，或被拒绝并给出原因（没有 `Secure` 的 `SameSite=None`、跨站响应中默认的 Lax、公共后缀或不匹配的 `Domain`、`__Secure-` / `__Host-` 规则、来自 http 的 `Secure`、过大）。
- **结论**：链路中传递的 id（`Mapped: dsp → uid=abc123, passed to ssp.example/setuid`）、“无 id”应答（`uid=0`、`undefined` ……：该用户没有 Cookie，或已选择退出）、合作方在自己的 URL 中未替换的占位符（`$UID`、`${UID}`、`[UID]`、`{uid}`、`{{.UID}}`——未替换的 id 占位符会导致匹配丢失；作为参数传递的 URL，例如 `redir=…` 或 AppNexus 式的 `getuid?<url>`，是下一方的模板，不会被标记）、被浏览器拦截的 Cookie、链路在哪里停止，以及——对于失败的运行——失败之前发生了什么。
- Cookie 罐遵循浏览器的存储模型：同名的仅主机 Cookie 与带 `Domain` 的 Cookie 是两个 Cookie（都会发送），http 响应不能替换 `Secure` Cookie，过期时间最长 400 天，每个域名最多 180 个 Cookie，含控制字符的 `Set-Cookie` 会被忽略。`Referer` 为页面的源，降级到 http 时不发送。
- **Run Again** 会复用 Cookie 罐，第二次运行即可看出映射是否稳定；**Cookie Jar** 按域名列出 Cookie；**Clear Cookies** 从头开始。Cookie 罐只存在于该窗口的内存中：绝不是 Mac 浏览器的 Cookie，也绝不写入磁盘。
- 同步请求在 Network 窗口中是 **User sync** 记录，每一跳都带有其 Cookie。它们在模拟模式与真实模式下都会发出（你按下了 Run），离线模式下只记录、不发出。

未模拟：真实浏览器的其他启发式机制（ITP 的分类、存储访问提示），以及 iframe 同步中的脚本。

## Prebid 标签页

在模拟的发布方页面上运行官方 [Prebid.js](https://prebid.org)：选择版本和竞价方，把它们的请求发往真实端点，并在设备上查看出价。

- **版本**：npm 上的所有正式版本；默认选择发布至少两周的最新版本（刚发布的版本可能带有新的回归问题，甚至是被篡改的发布）。该版本的文件——官方加载器 `dist/bundle.js?modules=…`、它的 manifest 与各分块——经由窗口的网络关口从 jsDelivr 获取，并缓存在 `~/Library/Caches/CcinnOpenRTB/prebid`，因此加载过的版本在离线模式下也能运行（此时各竞价方的请求只记录、不发出）。
- **竞价方**：**Add Bidder** 可搜索该版本的所有竞价适配器，包括别名及其 IAB GVL id（来自该版本的 `metadata/modules.json`）；每个竞价方的参数是 JSON。页面只加载你添加的竞价方所需的适配器，以及你用到的同意管理模块。该版本不存在的竞价方、不是 JSON 对象的参数、缺少代码、尺寸或竞价方的广告单元，都会在加载任何内容之前被标出。
- **广告单元**：代码（div id）、banner、video（outstream）或 native，以及尺寸。标签页一开始是空的：默认不会请求任何竞价方。**Insert Example** 会加入 Prebid 公开的 AppNexus 测试广告位（`placementId` 13144370）；运行它会向 AppNexus 发出真实的竞价请求。
- **同意（静态）**：TCF（是否适用 GDPR、TC 字符串；目的 1–11 及各竞价方的供应商均已同意）、US Privacy 与 GPP，以 `cmpApi: 'static'` 设置，不查询任何 CMP。
- **Run Auction**（⌘↩）加载页面并以你设置的超时调用 `pbjs.requestBids`；**Stop**（⌘.）卸载页面。其下方的一行写明会请求哪些竞价方，离线模式下则说明请求不会发出。
- **竞价方看到的是设备上的页面**：页面位于你填写的页面 URL（默认 `https://news.example/article`）——`location`、Prebid 的 referer 检测、`pageUrl` 和安全上下文都如此显示，且不会为它发出任何请求。它的请求由 WebKit 自己的 `Request` 构造（方法、请求头、请求体及其 `Content-Type` 与 Safari 发出的一致），带有设备浏览器的 User-Agent、`Accept-Language`、`Origin`、`Referer`（按默认的 `strict-origin-when-cross-origin` 策略，为页面的源）以及 `Sec-Fetch-*`；Android 上的 Chrome 还会带上其客户端提示（`Sec-CH-UA*`、`navigator.userAgentData`，Prebid 会将其读入 `device.sua`）。页面脚本读到的是设备的屏幕（iPhone 18 Pro 为 402×874、@3x）、视口、像素比、`navigator.platform`、`navigator.vendor` 与触点数。Prebid 使用生产配置运行（关闭 debug），适配器的行为与线上站点一致。
- **浏览器的规则**：需要预检的跨源请求会先发出 CORS 预检（`OPTIONS`，可在 Network 窗口中看到）；若竞价方的响应不允许页面的源——没有 `Access-Control-Allow-Origin`、带凭据的请求（Prebid 的 `withCredentials`）却返回 `*`、缺少 `Access-Control-Allow-Credentials: true`——响应就会像在 Safari 中一样丢失，**Log** 会说明原因。https 页面发出的 http 请求属于混合内容，会被拒绝（本机的 `localhost` 除外，便于本地测试竞价方）。页面只能读到竞价方公开的响应头。
- **结果**：**Bids** 列出每个出价：竞价方、CPM、尺寸、格式与广告单元。**Render** 把某个出价作为该竞价方的 OpenRTB 2.6 出价显示在设备上（`${AUCTION_PRICE}` 填入其 CPM，VAST 标签被包装，Native 取自其 ORTB 响应），并使用模拟器的广告位与监测。**Timeline** 按时间列出 Prebid 的事件：每个竞价方的请求、响应、无出价、超时与错误。**Syncs** 列出适配器请求的图片与 iframe 用户同步；**Use in Sync Tab** 把其中一个放到 [Sync](#sync-标签页) 标签页、同一个页面上，用其 Cookie 罐运行。**Log** 显示 Prebid 的警告与错误：无效参数、被拒绝的出价、同意问题。
- 每个竞价方的请求在 Network 窗口中是一条 **Bid request** 记录（来源 `prebid › page`），带有请求头与请求体；在模拟模式与真实模式下都会发出（你按下了 Run），离线模式下只记录、不发出。Prebid 自身的文件是 **Content** 记录。

**页面能访问什么**：一切都经过网络关口。`fetch`、XHR 与 `sendBeacon` 由应用发出。唯一能加载的脚本是所选版本的 Prebid 自身文件，从缓存以同源 `blob:` 脚本交给页面，WebKit 仍会校验其 `integrity`；其他任何脚本 URL 都会被拒绝并记入日志。用户同步的图片与 iframe 只列出、不加载。WebRTC 与 WebTransport（它们有自己的套接字）在每个框架中都被移除，Worker 被拒绝；点击链接不会跳转。内容安全策略（CSP）与 WebKit 内容规则列表拦截其他所有加载（样式表、标记中的图片、媒体、WebSocket、表单……），页面也无法跳转离开。每次竞价都是一次全新访问（先清空网站数据；`document.cookie` 只存在于内存中），其请求不带任何 Cookie——iPhone 上的浏览器 Safari 本来也不发送第三方 Cookie；要查看映射后的 id，请在 Sync 标签页中运行同步。

未模拟：在页面内渲染胜出者（`pbjs.renderAd`、Prebid Universal Creative）、广告服务器定向、用户 ID、RTD 与分析模块、Prebid Server（`s2sConfig`）、预检缓存（每个需要预检的请求都会预检一次），以及跨源重定向后 `Origin` 与 `Referer` 的变化。

## Network 窗口

边看广告边看它的请求。工具栏上的 **Network** 按钮会在上次所在的位置显示日志，或将其隐藏（**⌃⌘N**）；按钮的菜单、**Network** 菜单以及日志自己的标题栏都可以移动它：**Dock at Bottom（停靠在底部）**、**Dock at Right（停靠在右侧）**、**Separate Window（独立窗口）**。同一时间只在一个位置显示，对整个应用生效，并在下次启动时保留；所选的请求和筛选条件会随之移动。

- **停靠时**，日志是每个主窗口的一部分，显示该窗口的会话。拖动分隔条可以调整大小（双击恢复默认大小），可以折叠成标题栏，也可以关闭。设备会自动适应剩余空间，广告绝不会重新加载。
- **在独立窗口中**（也可用 **Window ▸ Network**、**⌥⌘N** 打开），它显示当前处于焦点的主窗口的会话。**Keep on Top（置顶）**（图钉，**⌃⌘T**）让该窗口保持在其他窗口之上，在每个桌面空间以及全屏的主窗口之上也是如此；当某个窗口弹出表单（真实模式确认框、提示框）时，它会退到该窗口之后，直到表单关闭。

无论是否停靠，日志都是同一个：

- **列表（List）**，实时更新：序号、自 Render 起的时间（`+312 ms`、`+7.23 s`、`+34:42`；精确的毫秒数在提示中）、类别、触发原因、主机与路径、模式、状态码与耗时；空间不足以显示各列时，每行分两行显示。列表会跟随最新的请求，直到你向上滚动；**Jump to Latest**（附带新请求的数量）或滚回末尾即可恢复跟随。
- **分段**：每次 Render、Reset、Lose 和模式切换都是一条细分隔线，因此包含多次播放的会话可以分段阅读。分隔线不是请求，导出中不会出现。
- **媒体文件会折叠其请求**：视频的字节范围请求，或 HLS 流的播放列表、密钥与分片，合并为一行，显示其数量、字节数和最差的结果；用三角形（或 → 与 ←）展开。播放器自行放弃的范围请求显示为 **dropped**，而不是失败。总数、搜索、关系树和导出仍然包含每一个请求。
- **This render（本次渲染）**（停靠时默认开启，独立窗口中默认关闭）只保留自上次 Render、Reset 或 Lose 以来的广告请求，并排除 Client、Sync 和 Prebid 标签页的请求。点击**标签**即可按类别筛选，并实时显示数量。
- **问题一目了然**：失败或返回 4xx/5xx 的请求、真实模式下没有发出的监测请求、以重定向结束的链路以及未知的宏，都会在列表中标出，在标题栏中计数（`23 sent · 2 failed · 1 unknown macro`），并有单独的标签。
- **关系树**：一个请求的父请求，是交付了“包含其 URL 的文档”的那个请求。每个 VAST 监测、媒体文件和伴随广告（其图片、HTML 或 iframe 伴随广告自身的加载与导航）都挂在交付它的 Wrapper 或 Inline 那一跳之下；由 `nurl` 或 `display.curl` 交付的素材中的监测、点击、导航和创意加载都挂在该请求之下；直接写在竞价响应中的 URL（`nurl`、`burl`、`lurl`、AdCOM 事件、AdCOM 横幅链接）没有父请求。重定向的每一跳挂在其监测请求之下。监测请求永远不会成为导航的父请求：同一次点击产生的请求共享同一个触发原因。
- **瀑布图**时间线。
- **详情**：URL 模板与展开后的 URL 并排显示并高亮宏，列出已替换和未知的宏、查询参数、请求头与响应头、重定向链，以及请求体和响应体的预览——JSON、VAST XML 与 HTML 可以选择 **Formatted**（其中的 JSON 字符串会先反转义）或 **Raw**。
- **筛选**：按类别、模式、问题和文本筛选。**Follow** 让最新的记录始终可见，**Clear** 清空当前会话的列表。
- **内容**类记录的标记有自己的颜色和图标，并说明它不是监测请求。VAST 标签或 Wrapper 的 URL 会把书写时的 URI 与实际请求的 URL 并排显示（播放器会展开其中的 VAST 宏）。请求头是实际发出的请求头。
- **导出 HAR 1.2**：每条记录带有自定义的 `_ccinn` 字段：`sequence`、`category`、`trigger`、`source`、`mode`、`delivery`、`parent`、`template` 和 `macros`。竞价请求的请求体导出为 `postData`。
- **Copy URL** 与 **Copy as curl**：curl 命令经过 shell 转义并使用 `--globoff`，因此 VAST 的 `[MACROS]` 不会被 curl 当作通配模式。竞价请求的请求体放在 `--data-raw` 中并保留换行（绝不使用 `--data-binary` 或 `-d`，它们会把以 `@` 开头的请求体当作要上传的文件）；其他控制字符写成 JSON 的 `\u00XX` 转义。
- 每个会话最多保留 10,000 条记录，超出时最早的记录会被丢弃。

| 类别 | 含义 |
|---|---|
| `win` | 竞价成功通知：`nurl`（2.x）或 `purl`（3.0） |
| `billing` | 计费通知：`burl` |
| `loss` | 竞价失败通知：`lurl` |
| `impression` | VAST `Impression`、Native `imptrackers` 与曝光类事件监测、AdCOM 曝光事件 |
| `viewability` | Native `eventtrackers` 2–4、AdCOM 事件 3–5、VAST `ViewableImpression` |
| `event` | VAST 监测事件：`creativeView`、`start`、四分位、`complete`、`progress`、`mute`、`pause`、`skip` 等 |
| `click` | Native `clicktrackers`、VAST `ClickTracking` 与 `CompanionClickTracking` |
| `navigation` | 点击跳转目标：Native `link.url`、VAST `ClickThrough`、`mraid.open`、`window.open`、链接 |
| `error` | 带 `[ERRORCODE]` 的 VAST `Error` URL |
| `verification` | VAST `AdVerifications` 的监测，例如 `verificationNotExecuted`，以及 OM 验证脚本本身 |
| `content` | 应用为渲染广告而请求的内容：VAST Wrapper 与标签、图片、媒体文件、Native `assetsurl`、`display.curl` 素材；应用商店页面所显示的公开商品页信息及其图片；Prebid.js 的文件及其版本列表 |
| `creative` | HTML 创意自己加载或尝试加载的一切 |
| `bidRequest` | 你在 Client 标签页中发送的竞价请求，或 Prebid.js 适配器在 Prebid 标签页中发出的请求，包括方法、请求头与请求体 |
| `userSync` | Sync 标签页发出的 Cookie 同步请求，每一跳都带有发送与设置的 Cookie |

HAR 导出中，模式记录在 `_ccinn.delivery`：`simulated`、`network`（即 Sent）、`blocked`、`offline`、`local`、`renderer` 或 `browser`；`_ccinn.mode` 是会话的监测模式。

| 模式 | 含义 |
|---|---|
| Simulated | 仅记录，未发出 |
| Sent | 由应用发出：真实模式下的监测请求，或内容请求 |
| Blocked | 创意尝试加载，被沙盒拦截 |
| Offline | 会话处于离线模式，因此没有加载的内容 |
| Local | 在本机提供：`data:` URL 或内置示例媒体 |
| Renderer | 由 Web 视图自身加载：真实模式下创意自身的加载、注入的脚本类监测 |
| Browser | 在默认浏览器中打开的点击跳转 |

## Assistant（AI 助手）

用你自己安装的 **Claude** 或 **Codex** 命令行工具，就当前会话提问：渲染的哪些步骤有异常、是否有自动点击或自动跳转、哪些监测触发了而哪些没有（以及原因）、这条广告可能由谁付费。点击工具栏的星星按钮或按 **⇧⌘A** 打开；它停靠在设备旁边，可以加宽，也可以弹出为独立窗口。**⌃⌘A** 新建对话，**⌥⌘A** 查看对话列表；Return 发送，⇧Return 换行，Esc 停止。

**它知道什么。** 设备上的这一次播放（或最近一次）：设备、广告位、模式、出价、问题列表、Log 时间线（含原因与偏移）、尚未触发的事件及原因、本次播放的每条 Network 记录（类别、触发、父级、主机、路径、参数、结果、耗时、重定向）、按主机的汇总、点击跳转链路与被拦截的自动跳转、控制台，以及素材、请求和响应的摘录。总量不超过 64 KB，最有用的排在最前；放不下的会明确说明。对话会记住它谈论的是哪一次播放：重新渲染之后，后续问题仍然针对原来那次，直到你勾选 **Include the new state（包含新的状态）**。回答会引用时间线偏移或 Network 记录，并区分「数据显示」与「推断」。

**发送什么、发给谁。** 按下发送之前什么都不会发出。之后，问题会**通过你自己的命令行工具和你自己的账号**发给 Anthropic 或 OpenAI；应用的网络闸门不覆盖该命令自身的流量。**What is sent（发送内容，眼睛图标）** 显示将要发送的完整原文。请求中的标识符——用户与设备 ID、IFA、IP 地址、位置、同意字符串、`buyeruid`、`eids` 等——默认脱敏，包括出现在 URL 中、百分号编码、base64 和哈希后的形式；「包含标识符」开关只对一个问题有效，从不记住。**离线模式不启动任何进程。** 每次提问在 Log 中记一条备注，绝不会是监测。

**广告无法利用它。** 素材、URL 和控制台内容由陌生人编写，可能藏有给 AI 的指令。它们被围栏标记为不可信数据，命令在没有任何工具的情况下运行：没有 shell、文件、MCP 服务器、联网、插件、钩子、技能、记忆或设置，运行在应用创建并删除的空文件夹里，环境变量干净；提示词走标准输入，绝不出现在命令行上。一旦它仍然尝试使用工具，立即终止。（Codex 没有「完全禁用工具」的开关：能关的都关掉，其余以只读方式运行，并且它仍会读取你自己的 `~/.codex/AGENTS.md`。）回答只是文本：其中的图片和 URL 都不会被加载，链接在打开前会先询问。

**可选的项目文件夹。** 按对话设置，默认关闭：Claude 可以读取（仅读取）你选择的一个文件夹，结合你的代码解释广告。Codex 不提供此功能，因为它只能通过 shell 读取文件。

**查找命令。** 先按你的登录 shell 的方式查找，再查常见安装目录；设置 ▸ Assistant 显示路径与版本，也可以另选路径。缺少安全规则所需选项的旧版本不会被运行，并会说明缺少哪一项。

**历史。** 每个对话一个文件，只有你可读，位于 `~/Library/Application Support/CcinnOpenRTB/Assistant/`：可搜索、重命名、永久保留或删除。启动时和每天清理一次：默认 30 天、100 个对话、20 MB。命令行工具自身不保存任何内容。

## 监测与宏

| 时机 | 触发的内容 |
|---|---|
| 竞价成功 | `nurl`（2.x）或 `purl`（3.0） |
| 渲染（内嵌广告须有任意部分进入视野） | `burl`、AdCOM 事件类型 1（loaded）与 2（impression）、Native `imptrackers` 以及事件为 1 的 `eventtrackers`。Native 广告在图标与主图加载完成或失败后触发（最迟在广告显示后 1 秒）。VAST 广告在第一个真正开始播放的广告的第一帧时触发 |
| 每个 VAST 广告的第一帧 | 该广告 Wrapper 链中每个文档的 `Impression` URL、它的 `creativeView` 监测，以及播放器不会运行的验证资源的 `verificationNotExecuted`（`[REASON]` 为 2）：关闭 Open Measurement 时是全部验证资源；开启时是没有 `omid` JavaScriptResource 的那些 |
| 验证脚本加载失败 | 它自己的 `verificationNotExecuted`，`[REASON]` 为 3，只触发一次（真实模式，开启 Open Measurement） |
| 可见 | Native `eventtrackers` 2–4、AdCOM 事件 3–5 与 VAST `ViewableImpression`，在满足 MRC 规则时触发（展示类：50% 可见持续 1 秒；视频：50% 可见持续 2 秒） |
| 播放 | `start`、`firstQuartile`、`midpoint`、`thirdQuartile`、`complete`、`mute`、`unmute`、`pause`、`resume`、`skip`、`fullscreen`、`close` 等，每个广告各触发一次；`progress` 每个时间点触发一次 |
| 伴随广告展示 | 该伴随广告的 `creativeView`（在其广告的曝光之后），并先触发相匹配的 Wrapper 伴随广告监测 |
| 图标展示 / 点击 | 图标图片显示在屏幕上后触发 `IconViewTracking`；点击时触发 `IconClickTracking`，随后把 `IconClickThrough` 记录为导航 |
| 点击 | Native `clicktrackers`（优先使用资源自身的链接）、VAST `ClickTracking`（轻点视频画面或 **Learn more**）或 `CompanionClickTracking`；随后把点击跳转记录为导航 |
| 竞价失败 | `lurl`，其 `${AUCTION_LOSS}` 为你选择的原因（获胜出价的所有 URL 都为 0，即 "Bid Won"）。未被选中的出价不会自动收到竞价失败通知 |
| 错误 | 带 `[ERRORCODE]` 的 VAST `Error` URL，例如 Wrapper 链最终没有广告时为 303，没有可播放的媒体文件时为 403（只有 VPAID 媒体的广告也是如此），广告类别被屏蔽时为 205，必需的伴随广告无法展示时为 602 |

| 类型 | 宏 |
|---|---|
| OpenRTB | `${AUCTION_ID}`、`${AUCTION_BID_ID}`、`${AUCTION_IMP_ID}`、`${AUCTION_SEAT_ID}`、`${AUCTION_AD_ID}`、`${AUCTION_PRICE}`、`${AUCTION_CURRENCY}`、`${AUCTION_MBR}`、`${AUCTION_LOSS}`、`${AUCTION_MIN_TO_WIN}`，以及它们的 `:B64` 变体（base64url） |
| OpenRTB 3.0 | `${OPENRTB_ID}`、`${OPENRTB_BID_ID}`、`${OPENRTB_ITEM_ID}`、`${OPENRTB_SEAT_ID}`、`${OPENRTB_MEDIA_ID}`、`${OPENRTB_PRICE}`、`${OPENRTB_CURRENCY}`、`${OPENRTB_LOSS}`、`${OPENRTB_MIN_TO_WIN}` 等；出价的 `bid.macro` 键写作 `${CUSTOM_KEY}` |
| Exchange | 裸的 `${KEY}` 是你在 Macros 面板中定义的宏 |
| VAST 4.x | `[ERRORCODE]`、`[TIMESTAMP]`、`[CACHEBUSTING]`、`[ADPLAYHEAD]`、`[CONTENTPLAYHEAD]`、`[ASSETURI]`、`[PLAYERSIZE]`、`[PODSEQUENCE]`、`[ADSERVINGID]`、`[UNIVERSALADID]`、`[DEVICEUA]`、`[IFA]`、`[REASON]`、`[OMIDPARTNER]`、`[APIFRAMEWORKS]` 等（取值经过 URL 编码；列表类宏逐项编码并保留字面逗号；已知但没有取值的宏为 `-1`） |

- **谁替换什么。** Exchange 的 `${…}` 宏只在 Exchange 会替换的地方被替换：竞价响应中的内联 `adm`、`nurl`、`burl`、`lurl`、OpenRTB 3.0 的 `purl`、AdCOM `display.event` 以及横幅链接。VAST 的 `[…]` 宏只由播放器替换，并且只在 VAST URL 中替换（监测 URL 以及 VAST 标签和 `VASTAdTagURI` 的请求 URI 都是如此）。之后才获取的文档——`nurl` 的响应、`display.curl` 素材、Wrapper 的响应、粘贴的 VAST 标签——其中的 `${…}` 会原样保留，检查器会给出警告：这些宏本应由 DSP 的服务器填好。Native 监测按原样发出。
- `[OMIDPARTNER]` 取自请求的 `source.ext.omidpn/omidpv`（例如 `Acme/7.1`），没有时在开启 Open Measurement 期间为 `CcinnOpenRTB/1.0`；`[APIFRAMEWORKS]` 在开启时为 `7`（OMID-1），关闭时为空（播放器不运行 VPAID 或 SIMID）。
- `[ASSETURI]` 是播放器选中的媒体文件，`[BREAKPOSITION]` 在 CTV 插播中为 1（前贴片），其他情况为 4（独立展示），`[ADCOUNT]` 是将要播放的广告数，`[TIMESTAMP]` 使用设备的时区，否则使用 UTC。
- 未知的宏会原样保留，并在检查器和该记录的详情中报告。
- 宏的取值可以编辑：成交价（默认为出价）、加密价格（一个不透明字符串，原样替换 `${AUCTION_PRICE}`）、竞价 ID、竞价失败原因以及自定义宏。**Macros** 标签页以浅色显示默认值及其来源（出价、竞价请求、响应、模拟器），标出你修改过的值，说明哪些输入不会被使用（粘贴的请求中另有取值、价格不是数字），并可逐行或全部（**Reset All**）还原。

## Open Measurement

应用通过 IAB Open Measurement SDK 为验证服务商（IAS、DoubleVerify、DSP 自己的验证）测量广告：广告 SDK 把服务商的脚本交给 OM SDK，由 OM SDK 运行这些脚本并把会话事件发给它们。模拟器用自己的 OM 服务做同样的事（本项目自己编写的 JavaScript，而不是 IAB 需授权的 `omsdk-v1.js`），它遵循 IAB OM 验证客户端的协议，因此服务商真实的脚本也能注册并收到事件。设备下方的 **OM** 菜单用来开启（默认）或关闭它。

- **会运行什么**：带 `JavaScriptResource apiFramework="omid"` 的 VAST `AdVerifications/Verification`（内联广告与每一层 Wrapper，也包括 VAST 3 的 `Extension` 写法），以及 Native 1.2 中 event 为 555、method 为 2 的 `eventtrackers`（带 `ext.vendorKey` 与 `ext.verification_parameters`）。HTML 创意的 Web 视图中也会注入 OM 服务，创意自带的验证脚本可以找到它。
- **在哪里运行**：真实模式下，每个脚本都在各自独立的隐藏 Web 视图中加载，使用设备的 User-Agent；它在 Network 窗口中是一条 `verification` 条目（"OM verification script"），它发起的请求是它的子条目。模拟和离线模式下脚本只记录，不加载。离开真实模式、重新渲染和 Reset 都会立即停掉这些脚本。
- **会话**：每个 VAST 广告一个会话（Ad Pod 中每个广告各有一个，带各自的脚本），每个 Native 广告一个，每个 HTML 广告一个。脚本会收到 `sessionStart`（集成方、服务 `omsdk` `1.6.12-ccinnopenrtb`、应用的 Bundle ID、设备，以及它自己的 `verificationParameters`）、`loaded`（是否可跳过、跳过时间点、是否自动播放、位置）、`impression`（VAST 广告的第一帧、展示类广告渲染完成时）、`geometryChange`、媒体事件（带时长和音量的 `start`、四分位、`complete`、`pause`、`resume`、`volumeChange`、`skipped`、`playerStateChange`、`adUserInteraction`）、`sessionError` 与 `sessionFinish`。较晚注册或较晚启动的脚本（例如 Native 视频的 VAST 在广告渲染后才解析完成）会先收到之前发生过的事件：先是 `sessionStart`，然后按顺序是其他事件，最后是最新的几何信息。
- **几何信息**：`percentageInView` 就是模拟器自己的可见比例（向下取整），因此 OM 报告的可见程度绝不会超过可见性计时所认定的（49.5% 记为 49，而不是算作可见的 50%）。原因（reasons）取决于是什么遮住了广告：信息流把广告滚出视野时为 `viewport`，内嵌横幅滑出广告位时为 `clipped`，全屏广告被底部面板或应用内浏览器遮挡时为 `obstructed`，跳转到其他应用后为 `backgrounded`。
- **`verificationNotExecuted`**：第一帧时只为播放器不会运行的验证资源触发（`[REASON]` 为 2）；脚本加载失败（HTTP 错误、网络错误，或 15 秒内未加载完成）时触发它自己的，`[REASON]` 为 3，并关闭它的页面；超出每次渲染 20 个脚本上限的会被拒绝，`[REASON]` 为 1。
- **OM 控制台**：控制台中的 **OM** 行显示每个会话、发出的每个事件（附可见比例）、每个脚本的加载情况和它注册了什么，以及它调用了哪些模拟器不支持的功能（`attest`、`injectJavaScriptResource`、JavaScript 会话客户端）。
- **集成方**：请求的 `source.ext.omidpn` / `omidpv` 指明集成方（用于 `[OMIDPARTNER]` 和 `sessionStart`）；没有时使用模拟器自己的 `CcinnOpenRTB` 1.0。
- **未模拟**：IAB 自己的服务脚本、友好遮挡物（friendly obstructions）、`attest`，以及由创意中的 JavaScript 会话客户端驱动的会话。

## 与你的编程助手协作

你在一个终端里开发 ADX，那里的 Claude Code（或 Codex）有你的代码；渲染结果在这里。本应用可以作为该助手的 MCP 服务器，让两边一起回答同一个问题：助手有代码和工具，应用有证据。

1. **设置 ▸ Coding agents ▸ Let local coding agents connect**（默认关闭）。**Also render what they send** 是第二个开关。
2. 在同一页复制命令，到你的项目目录里执行；其中是你正在运行的应用的实际路径：

   ```bash
   claude mcp add ccinnopenrtb -- /Applications/CcinnOpenRTB.app/Contents/MacOS/CcinnOpenRTB --mcp
   codex mcp add ccinnopenrtb -- /Applications/CcinnOpenRTB.app/Contents/MacOS/CcinnOpenRTB --mcp
   ```

   同一页也可以复制项目用的 `.mcp.json`。`--mcp` 是应用自己的程序、不带窗口：它在标准输入输出上应答 MCP，并把调用转给正在运行的应用。它从不打开应用；应用没有运行、或没有允许编程助手连接时，每个工具都会如实说明，并告诉你在哪里打开。

**一个完整的例子**：你的交易平台会包装每个 `adm` 并注入一个计费像素。你在这里渲染它返回的响应，看起来不对。在终端里问：

> *模拟器里这次投放的监测能上报成功吗？我们代码里嵌入的内容会不会影响渲染？*

助手调用 `get_report`（时间线，带时间偏移和 Network 条目号）、`check_trackers`（声明的每个监测链接：将会发送的 URL、哪里有问题、是否触发、为什么没有触发）和 `get_markup`（你发送的 `adm`，以及设备实际收到的内容），再读你的代码，把两边合在一起回答：*"T4（计费像素）里的 `${AUCTION_PRICE}` 没有被替换：`wrap.go:118` 在宏替换之后才注入它。`wrap.go:131` 的遮罩盖在创意上面，所以 +2.10 s 的点击没有打开任何页面。"* 修复之后，它用新代码构造响应，调用 `validate`，或在它自己的窗口里 `render`。

也可以在应用里提问：工具栏的 **Agents** 按钮就当前窗口的内容向你的编程助手提问，先显示会分享的全部内容，再在这里显示回答和它依据的 `文件:行号`（只有你点击时才在你的编辑器里打开）。已连接的助手会收到通知，但多数助手只在你要求时才会去看：对它说“回答我在 CcinnOpenRTB 里的问题”，或使用同名提示词（在 Claude Code 中是 `/mcp__ccinnopenrtb__answer_my_questions`）。没有连接时，**Copy Question with Evidence** 给出可以粘贴的纯文本。

| 工具 | 作用 |
|---|---|
| `list_sessions`、`get_session` | 应用的各个窗口：设备、广告位、模式、渲染了什么、什么已经过期 |
| `validate` | 解析响应（及其请求）：各个出价，以及带 JSON 路径的问题。不触碰任何窗口 |
| `render` | 在助手自己的窗口里渲染响应，等待，并返回报告 |
| `get_report`、`get_network`、`get_markup`、`get_screenshot`、`explain_issue` | 证据：时间线、什么没有触发及原因、请求、重定向、被拦截的自动点击、控制台、带行号的标记、设备的图片 |
| `check_trackers` | 监测能否上报？针对一次播放，或一个完全没有渲染的响应 |
| `interact` | 点按、返回、旋转、可见比例、关闭、等待 |
| `list_questions`、`claim_question`、`answer_question`、`ask_user` | 问题板 |

提示词（prompts）：*check this delivery*、*why did it not render*、*review my ADX code against this render*、*answer my questions from the app*。

**任何助手都做不到的事**：进入、确认或保持真实模式；发送通知或任何监测请求；跟随点击的重定向；离开离线模式；读取文件；替换你正在看的内容（只能用为助手打开的窗口，或你用 Agents 按钮允许的窗口）。因此助手永远无法知道监测服务器是否应答：只有真实模式能得到状态码，而真实模式只有你能进入。助手读到的一切内容中，粘贴的请求里的标识符都被替换为 `[redacted:名称]`，除非你选择在退出应用之前包含它们。助手做的每件事都是该窗口日志中的一行；设置页列出已连接的助手，并可 **Disconnect**。

## 兼容性

| 规范 | 版本 | 说明 |
|---|---|---|
| OpenRTB | 2.0 – 2.6 | 版本通过字段推断：存在 `mtype` 或其他 2.6 字段时为 2.6，存在 `burl` 或 `lurl` 时为 2.5，否则为 2.x。 |
| OpenRTB + AdCOM | 3.0 + AdCOM 1.0 | `display`（`adm`、`banner`、`native`、`event`）、`video` 与 `audio`（`adm`、`curl`）、`bid.macro`。 |
| OpenRTB Native | 1.0、1.1、1.2 | 支持带外层 `{"native": …}` 与不带外层两种形式。没有竞价请求时，1.0/1.1 的 data 资源类型会被推断，并标记为 "inferred"。 |
| VAST | 2.0、3.0、4.0、4.1、4.2 | 最多 5 层 Wrapper、Ad Pod、带 `required` 的伴随广告、行业图标（图片 `StaticResource`）、`BlockedAdCategories`。永远不会选择 VPAID 媒体：只有 VPAID 媒体的广告报告错误 403。OMID 验证脚本（`apiFramework="omid"`）在 [Open Measurement](#open-measurement) 下运行；SIMID 只列出，不执行。`allowMultipleAds="false"` 的 Wrapper 收到 Ad Pod 时，会播放该 Pod 的第一个广告并在检查器中给出警告；更严格的播放器会把这种情况视为没有广告（错误 303）。 |
| MRAID | 3.0 | 注入到 HTML 创意中的兼容层，每一次桥接调用都会被记录。 |
| Open Measurement | OM SDK JS 1.6 协议 | 模拟器自己的 OM 服务，与 IAB 验证客户端兼容（直接调用与 `postMessage`）；支持 VAST `AdVerifications`、Native 1.2 event 555（IAB《OpenRTB Advisory for Open Measurement SDK》）、`source.ext.omidpn/omidpv`。 |

CcinnOpenRTB 支持 **macOS 14 Sonoma 及以上**（Apple 芯片与 Intel）。

### 设备

| 类别 | 设备 |
|---|---|
| iPhone | iPhone SE（第 3 代）、13 mini、15、15 Plus、15 Pro、15 Pro Max、16 Pro、16 Pro Max、16e、17、Air、17 Pro、17 Pro Max、18 Pro、18 Pro Max（刘海、灵动岛或 Home 键，各有各的安全区） |
| Android 手机 | Pixel 8、Galaxy S24 |
| 折叠屏 | iPhone Duo（展开 951×669 pt，折叠后为 iPhone 式外屏）、Galaxy Z Fold5、Pixel Fold，可折叠或展开 |
| 双屏 | Surface Duo：单屏，或跨越 34 pt 的铰链 |
| 平板 | iPad（第 10 代）、iPad Pro 11"（第 4 代）、iPad Pro 11"（M5） |
| CTV | Apple TV 4K、Google TV（4K 电视）、Fire TV Stick 4K Max（第 2 代）、Roku Express（1080p）：1920×1080 pt，遥控器操作，不支持点击跳转 |

每台设备都带有 OpenRTB `devicetype`、操作系统及版本（iOS / iPadOS / tvOS 27.2，Android 17——Surface Duo 停留在 12——，Android TV 14，Fire OS 8.1.8.5，Roku OS 15.3）、其应用内 Web 视图的 User-Agent（iPad 使用其 Web 视图发出的桌面级 User-Agent）和屏幕几何信息（尺寸、缩放倍率、圆角、安全区、刘海/开孔、铰链或折叠后的屏幕）。这些信息用于渲染、选择 VAST 媒体文件、展开 `[DEVICEUA]` 等宏，并作为真实模式下监测请求以及 Client 标签页所发竞价请求的 User-Agent。CTV 只支持横屏。新窗口默认使用 iPhone 18 Pro。

## 安装

1. 从 [最新 Release](https://github.com/whiteCcinn/ccinnopenrtb/releases/latest) 下载 `CcinnOpenRTB-<版本>.dmg`（或 `.zip`）。
2. 打开磁盘映像，把 **CcinnOpenRTB** 拖入 **应用程序**。
3. 应用使用 ad-hoc 签名，未经过 Apple 公证。首次打开时请右键点击应用并选择**打开**，或执行：

   ```bash
   xattr -dr com.apple.quarantine /Applications/CcinnOpenRTB.app
   ```

每个 Release 都附带 `SHA256SUMS.txt` 校验和。

### 更新

选择 **CcinnOpenRTB ▸ Check for Updates…（检查更新…）**。如果有新版本，CcinnOpenRTB 会显示更新内容。**Download & Open（下载并打开）** 会把磁盘映像保存到“下载”文件夹，按该版本的 `SHA256SUMS.txt` 校验后再打开。退出 CcinnOpenRTB，然后把新版本拖到 **应用程序** 文件夹即可。

CcinnOpenRTB 每天也会在后台自动检查一次，可以在 **Settings ▸ General** 中关闭。检查只访问 GitHub 的公开 Releases API，每一跳都走 https，也可以选择 **Skip This Version（跳过此版本）**。

项目主页、发布说明和问题反馈入口也在 **Help** 菜单、“关于”窗口和 **Settings ▸ General** 中。

## 快速开始

1. 选择一个内置示例，或在右侧的 **Response** 编辑器中粘贴 OpenRTB 竞价响应、裸 `adm` 或 VAST 标签 URL。
2. 选择设备、方向和广告位，然后点击广告位或按 **⌘R**：左侧的模拟器会渲染所选出价；设备名称旁的标签说明这是哪种广告，点击它可以查看讲解。
3. 按 **⌃⌘N**（或点击 **Network** 按钮）在广告下方显示 Network 日志，观察监测请求的触发。拖动 **Viewability** 滑块，或使用 **Fire** 按钮，触发更多事件。
4. 可选：在 **Request** 中粘贴竞价请求，选择其他 seat 或出价，设置成交价或其他宏的取值。

也可以从请求开始：打开 **Client** 标签页，填写端点和竞价请求，然后按 **⌘↩**。响应会显示在设备上。或者从 Prebid.js 开始：打开 **Prebid** 标签页，添加竞价方及其参数，然后按 **⌘↩**。

| 快捷键 | 作用 |
|---|---|
| **⌘↩** | 发送请求（Client 标签页）、运行同步（Sync 标签页）、运行竞价（Prebid 标签页） |
| **⌘O** | 在 Response 编辑器中打开文件 |
| **⌘R** | 渲染所选出价 |
| **⌘1** … **⌘8** | 面板的标签页：Client、Sync、Prebid、Response、Request、Inspector、Macros、Log |
| **⌥⌘→** | 旋转设备（编辑文本时无效） |
| **⌘S** | 保存请求及其响应（Client 标签页） |
| **⌃⌘N** | 在上次的位置显示或隐藏 Network 日志 |
| **⌥⌘N** | Network 窗口 |
| **⌃⌘T** | Network 窗口置顶 |
| **⌥⌘R** | 录制设备、停止录制 |
| **⌥⌘C** | 复制设备截图 |
| **⌘K** | 清空 Network 日志 |
| **⌘,** | 设置 |

更多快捷键请查看菜单。

## 设置

- **General（通用）**
  - 外观。
  - 自动检查更新，以及 **Check Now（立即检查）**。
  - 版本号与项目链接。
- **Modes（模式）**：逐行说明离线、模拟与真实模式分别加载什么、发出什么。每个会话都从模拟模式开始（如果其窗口处于离线模式，则从离线模式开始）。这是有意不做成设置项的：真实模式只能按会话开启，并且需要确认。
- **Network（网络）**
  - **Request timeout（请求超时）**：5、10、15、30 或 60 秒，默认 15 秒。
  - **Open click-throughs in browser in Real mode（真实模式下在浏览器中打开点击跳转）**：默认关闭，此时真实模式会在设备上跟随点击跳转。开启后，改由默认浏览器打开并跟随。
- **Assistant（AI 助手）**
  - Claude 或 Codex、检测到的路径与版本（**Detect Again**）、自定义路径、模型（默认由命令自己决定）和时间限制（默认 180 秒）。
  - 对话的保留策略，以及 **Delete All（全部删除）**。

- **Coding agents（编程助手）**
  - **Let local coding agents connect**（默认关闭）和 **Also render what they send**（默认关闭）：见[与你的编程助手协作](#与你的编程助手协作)。
  - 已连接的助手，可 **Disconnect**；请求中的标识符默认不包含，可选择在退出之前包含；把应用添加到 Claude Code 或 Codex 的命令。

## 从源码构建

环境要求：macOS 14+，Xcode 16 或更高版本（Swift 6）。

```bash
git clone https://github.com/whiteCcinn/ccinnopenrtb.git && cd ccinnopenrtb
swift build                          # Debug 构建
swift test                           # 单元测试、渲染器测试与端到端验收测试
scripts/build-app.sh --open          # 构建 dist/CcinnOpenRTB.app 并启动
scripts/package-release.sh 1.11.0    # 在 dist/ 中生成通用架构 .app、.zip、.dmg 与校验和
```

应用包的 `Info.plist` 即 `Resources/Info.plist`，版本号由构建脚本写入。它允许明文 http（见 [SECURITY.md](SECURITY.md)）：打包后的应用受 App Transport Security 约束，`swift run` 则不受约束，因此由测试检查该文件。

### 用于检查的启动参数

```bash
dist/CcinnOpenRTB.app/Contents/MacOS/CcinnOpenRTB --sample ortb26-vast42-verification --device iphone-17-pro \
  --snapshot /tmp/vast.png --export-har /tmp/vast.har --quit-after-snapshot
```

| 参数 | 作用 |
|---|---|
| `--sample <id>` | 加载一个内置示例（即 `SampleLibrary` 中的 id）并渲染。加上 `--no-render` 则只加载。 |
| `--device <id>`、`--landscape`、`--folded`、`--spanned` | 设备及其姿态。 |
| `--placement <名称>`、`--visibility <0…1>`、`--zoom fit\|<倍率>` | 广告位（`in-feed`、`interstitial` 等）、广告的可见比例、画布缩放。 |
| `--mode offline\|simulated\|real` | 会话的模式。`real` 只会弹出确认框：命令行永远不能自行开启真实模式。 |
| `--snapshot <file.png>` | 在 `--snapshot-delay <秒>`（默认 4）之后、窗口绘制完成时把主窗口渲染为 PNG，并绘入当前视频帧以及弹出的表单（例如真实模式确认框）。`--quit-after-snapshot` 会在之后退出，并取消尚未确认的确认框。 |
| `--export-har <file.har>` | 在截图之后写出该窗口的网络日志（HAR 1.2，`_ccinn` 中带有父子关系）。 |
| `--open-network` | 打开 Network 窗口。 |
| `--network off\|bottom\|right\|window` | Network 日志的显示位置，仅对本次运行有效。 |
| `--demo-network` | 用合成的记录填充 Network 窗口，无需渲染广告即可检查该窗口。 |
| `--snapshot-network <file.png>` | 将 Network 窗口渲染为 PNG（可配合 `--snapshot-delay <秒>`、`--quit-after-snapshot`），无需屏幕录制权限。 |
| `--network-layout list\|tree\|waterfall`、`--network-select <序号>` | 截图时使用的布局和选中的请求。 |
| `--record <文件>` | 在示例渲染时录制设备，然后退出：`.mp4`、`.gif` 或 `.png`。见下文。 |
| `--no-update-check` | 跳过自动更新检查。 |
| `--mcp` | 不带窗口：在标准输入输出上为编程助手提供 MCP 服务器，把调用转给正在运行的应用。 |

#### 文档素材

`--record` 配合上面的参数，为内置示例生成视频、GIF 和截图。它拒绝真实模式，也拒绝内置示例以外的任何输入；写出文件后退出，退出状态码表示是否成功。

```bash
CcinnOpenRTB --sample ortb26-vast30-skippable --mode offline --no-update-check \
  --record /tmp/vast.mp4 --record-sound --record-background white \
  --record-steps "wait 3; tap 200,400; wait 2; back; wait 1; rotate; wait 2"
```

| 参数 | 作用 |
|---|---|
| `--record-seconds <秒>` | 录制时长（`.png`：多久之后截图，默认 3 秒）。不指定时，录到步骤执行完；没有步骤时，录到广告结束。 |
| `--record-steps "…"` | 依次在设备上执行的步骤，用 `;` 分隔：`wait <秒>`、`tap <x>,<y>`、`drag <x>,<y> <x>,<y>`（设备屏幕上的点）、`press <x>,<y>`（窗口上的点：工具栏、标签页和面板）、`back`、`rotate`、`fold`、`scroll <点>`（信息流）、`zoom fit\|<倍率>`、`visibility <0…1>`、`close`、`render`。 |
| `--record-background window\|white\|black` | 设备周围的背景。 |
| `--record-shape device\|square\|wide` | 画面形状（步骤中有旋转或折叠时默认为正方形）。 |
| `--record-area device\|window` | 只录设备，或录整个主窗口。`--record-window <宽>x<高>` 设置窗口大小。 |
| `--record-fps 30\|60`、`--record-sound`、`--record-no-touches` | 与菜单中的选项相同；默认不录声音。 |
| `--record-width <像素>` | GIF 的宽度（默认 480，最大 1200）。 |

## 架构

```
CcinnOpenRTB（SwiftUI 应用：外壳、模拟器、渲染器、Network 窗口）
 └─ CcinnOpenRTBKit   网络监视器：模拟/真实分发、不自动重定向的 URLSession 传输层、HAR、curl；示例媒体；更新；面向编程助手的 MCP 服务器
     └─ RTBKit        仅依赖 Foundation：OpenRTB 2.x/3.0、Native、VAST 解析与 Wrapper 解析、宏、监测计划、设备、校验、示例
```

- **确定性的核心**：RTBKit 只依赖 Foundation，不做任何 I/O。解析、Wrapper 合并、宏展开和监测计划都是输入的纯函数，因此监测请求的顺序由单元测试覆盖。VAST Wrapper 的请求通过 `VASTFetcher` 协议完成，由应用基于网络监视器实现。
- **通往网络的唯一关口**：所有请求都经过同一个分发策略——监测请求、内容、媒体播放器的字节范围请求、HLS 播放列表与分片，以及你在 Client 标签页中发送、或 Prebid.js 适配器在 Prebid 标签页中发出的竞价请求都是如此。传输层只能凭发送许可调用；该策略不会为模拟模式或离线模式下的监测请求签发许可，离线时也不会为远程内容签发许可。切回模拟模式后，监测请求的重定向链会在下一跳之前停止。
- **每一跳都可见**：传输层每次只发送一个请求，从不跟随重定向。监视器记录每个 3xx 响应，并自行跟随。
- **输入永不导致崩溃**：类型错误和缺失字段会成为带位置信息的校验问题，未知字段会被保留。
- **并发安全**：项目在 Swift 6 严格并发模式下编译。网络更新会先合并再送到界面，大量监测请求同时到来也不会卡住窗口。

## ccinn 系列

同样注重设计、速度与细节的原生 macOS 工具：

| 应用 | 简介 |
|---|---|
| [**CcinnMongo**](https://github.com/whiteCcinn/ccinnmongo) | 原生 MongoDB 客户端，支持 2.6 到 8.x 的所有版本，同时支持旧版 `OP_QUERY` 与新版 `OP_MSG` 协议。 |
| [**CcinnStarRocks**](https://github.com/whiteCcinn/ccinnstarrocks) | 原生 StarRocks 客户端：分区、Tablet 与倾斜分析、物化视图、运行中任务，以及带补全和图表的 SQL。 |
| [**CcinnRedis**](https://github.com/whiteCcinn/ccinnredis) | 原生 Redis 客户端，支持 Redis 2.8 → 8.x 与 Valkey，覆盖单机、Sentinel、Cluster 与代理部署。 |
| [**CcinnBucket**](https://github.com/whiteCcinn/ccinnbucket) | 对象存储浏览器，支持 Amazon S3、S3 兼容服务与阿里云 OSS。 |
| [**CcinnMysql**](https://github.com/whiteCcinn/ccinnmysql) | 原生 MySQL、MariaDB 与 Percona 客户端，支持 5.5 → 9.x：TLS 与全部认证插件、InnoDB 锁、Top 语句、复制、可视化 EXPLAIN 与安全的行内编辑。 |
| [**CcinnPsql**](https://github.com/whiteCcinn/ccinnpsql) | 原生 PostgreSQL 客户端，支持 9.6 → 18：阻塞树、索引与膨胀分析、复制与复制槽、可视化 EXPLAIN ANALYZE，并识别 PgBouncer 与 Pgpool。 |
| [**CcinnClickHouse**](https://github.com/whiteCcinn/ccinnclickhouse) | 原生 ClickHouse 客户端，支持 22.8 → 26.x：引擎族、Part 与压缩、Merge、Mutation、复制、查询日志分析与集群拓扑。 |
| **CcinnOpenRTB** *（本项目）* | 原生 OpenRTB 广告渲染与监测模拟器：在模拟的手机、折叠屏、平板和电视上呈现 OpenRTB 2.x/3.0、Native 1.0–1.2 与 VAST 2.0–4.2 广告，并实时展示每一个监测请求。 |

## 贡献者

- [whiteCcinn](https://github.com/whiteCcinn)

<a href="https://github.com/whiteCcinn/ccinnopenrtb/graphs/contributors"><img src="https://contrib.rocks/image?repo=whiteCcinn/ccinnopenrtb" alt="贡献者"></a>

## Star 趋势

[![Star 趋势图](https://api.star-history.com/svg?repos=whiteCcinn/ccinnopenrtb&type=Date)](https://star-history.com/#whiteCcinn/ccinnopenrtb&Date)

## 参与贡献

欢迎贡献！请先阅读 [CONTRIBUTING.md](CONTRIBUTING.md)；安全问题请按照 [SECURITY.md](SECURITY.md) 私下报告。

## 许可证

[MIT](LICENSE) © 2026 whiteCcinn。OpenRTB、AdCOM、Native 与 VAST 是 IAB Tech Lab 制定的规范；本项目与 IAB Tech Lab 无关，也未获得其背书。
