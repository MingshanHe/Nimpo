# 上架 App Store

iPhone 版和 Mac 版用同一个 bundle ID（`com.mingshanhe.nimpo`），在 App Store Connect 里是**同一个 App**（iOS 和 macOS 两个平台，买一次两边都能用）。构建已经由 GitHub 每次推送自动上传（`.github/workflows/build.yml`），TestFlight 里的构建可以直接选来提交审核。

## 仓库里已经准备好的

| 东西 | 在哪 |
|---|---|
| 商店版代码 | App Store / TestFlight 版不带自己的更新功能；有「通过 Apple 登录」；打开 AI 前弹同意说明；设置 → 关于 里有隐私政策和帮助链接；可以在 App 里删除账号 |
| 隐私政策、技术支持网址 | `site/privacy.html`、`site/support.html`，发布后在 https://mingshanhe.github.io/Nimpo/privacy.html 和 …/support.html |
| 商店文字 | `metadata/zh-Hans/`：名称、副标题、描述、关键词、推广文本；`metadata/review_information/notes.txt` 给审核员的说明 |
| 截图 | 原图由 Actions → App Store →「截图」生成；加标题后放在 `screenshots/ios/zh-Hans/`、`screenshots/mac/zh-Hans/`（见下面「截图」） |
| 上传文字和截图 | Actions → App Store →「上传商店资料」（只填资料，不提交审核） |

## 你在 App Store Connect 里要做的（按顺序）

1. **App 信息**
   - 主要语言：**简体中文**（文字都只写了简体中文；主要语言是英文的话，英文那份也必须填）。
   - 类别：教育（主要）、参考（次要）。`上传商店资料` 会填。
   - 内容版权：选「不包含、不显示、不访问第三方内容」（课程是自己写的）。音频见下面「音频版权」。
2. **价格与销售范围**
   - 价格：免费。
   - 销售范围：先**取消「中国大陆」**，其他都选（原因见下面「中国大陆」）。
3. **App 隐私**（「数据类型」问卷）
   - 设置了同步服务器（Supabase）时选「收集数据」，勾这三项，每项都选：用于 App 功能、与用户身份关联、**不**用于追踪：
     - 联系信息 → 电子邮件地址
     - 标识符 → 用户 ID
     - 用户内容 → 其他用户内容（学习记录、随手记、AI 陪练的内容）
   - 没设置同步服务器（商店版里不显示登录）时选「不收集数据」。
   - 隐私政策网址：`https://mingshanhe.github.io/Nimpo/privacy.html`
4. **年龄分级**：问卷里全部选「无 / 否」（没有不受限的网页访问、没有用户之间的聊天、没有广告、没有用户生成内容给别人看），结果应该是 4+。
5. **iOS 版本 1.0**
   - 运行 Actions → App Store →「上传商店资料」，填好文字和截图；在网页上再看一眼。
   - 「App 审核信息」：联系人姓名、电话、邮箱要自己填（这几项不放在仓库里）；不需要演示账号（不登录也能完整使用）。
   - 「构建版本」：选 TestFlight 里最新的那个。
   - 提交审核。
6. **macOS 版本 1.0**：同上（同一个 App 里切到 macOS 平台）。可以和 iOS 一起提交，也可以晚一点。

## 截图

App Store 至少要：iPhone 6.9 寸（1320×2868 或 1290×2796）3–10 张；Mac（2880×1800 等）1–10 张。

1. Actions → App Store → Run workflow，选「截图」。跑完在这次运行的 Artifacts 里下载 `screenshots-iphone`、`screenshots-mac`，解压到 `build/screenshots/raw/iphone/`、`build/screenshots/raw/mac/`。
2. 加标题、拼成商店尺寸：`appstore/frames/render.sh`，生成到 `appstore/screenshots/`。
3. 提交到 GitHub，再运行「上传商店资料」。

截图用的是演示模式（启动参数 `-NimpoDemo`，模拟两周的学习记录，只在内存里），界面都是 App 的真实界面。

## 同步服务器（决定要不要在 1.0 带同步）

商店版只能用编译时写进去的服务器。仓库的 Secrets 里还没有 `NIMPO_SUPABASE_URL` / `NIMPO_SUPABASE_ANON_KEY`，所以现在的商店版**不显示登录和同步**。

- **要同步**：按 `docs/SETUP.md`「4. 同步服务器」建好 Supabase（建表、邮箱验证码、Google、**Apple**），把两项填进 GitHub Secrets，推一次代码重新编译。上 App Store 后不要关「允许新用户注册」。
- **先不带同步**：把 `metadata/zh-Hans/description.txt` 里「【iPhone 和 Mac 同步】」那一段删掉或改成「即将推出」，App 隐私选「不收集数据」。

## 中国大陆

在中国大陆的 App Store 上架要先办 **ICP 备案**（App 备案，要用国内的服务器和身份），2026 年 11 月起 App Store Connect 里还要填安全评估和「AI 生成合成内容」的合规声明；用境外大模型（Claude 等）的 AI 功能在大陆基本过不了。所以建议：

- 1.0 先上**大陆以外**的地区（香港、台湾、日本、新加坡、美国等）。大陆用户可以用外区 Apple ID 下载，或者继续用 TestFlight 公开链接。
- 以后要上大陆区：办 App 备案（服务器要换到国内云），并且大陆版去掉或换掉 AI 功能。

## 以后收费

价格还没定，1.0 先免费上架最省事（审核快，隐私问卷简单）。之后：

- **会员（推荐）**：用 StoreKit 2 的自动续期订阅。免费版每天学习量有上限，会员不限量、内置 AI（不用自己填密钥；这需要自建一个转发 AI 请求的服务器，并在隐私政策里写明）。
- **广告**：要加广告 SDK、弹「允许追踪」、隐私问卷要重填，对学习体验影响大，不太推荐。
- 不管哪种，都要先在 App Store Connect →「协议、税务和银行业务」签**付费 App 协议**、填税务和银行信息。审核要几天到几周，可以现在就开始办。

## 音频版权（收费前要处理）

课程音频是用 `edge-tts`（微软 Edge 朗读接口）合成的 Nanami / Keita 声音。这个免费接口的条款没有明确允许商用。免费阶段风险较小；**开始收费之前**，建议改用微软 Azure 语音服务的正式接口（同样的声音，按量付费，每月有免费额度）重新生成一遍 `Sources/NimpoKit/Resources/Content/audio/`。
