# 安装和设置

按顺序做：先从 GitHub 下载 Mac 版和 iPhone 版装好，再（可选）设置同步和 AI。
不设置同步和 AI 也能完整学习，记录只存在各自的设备上。

---

## 1. 下载

代码推到 GitHub 的 `main` 分支后，Actions 会自动跑 `Build`（大约 15 分钟）：检查课程内容、跑 `NimpoChecks`（排期、规则、两台设备同步、AI 请求格式）、打包 Mac 版、编译 iPhone 版，全部通过后发布到仓库的 **Releases**。

**下载网页：https://mingshanhe.github.io/Nimpo/** ——在 Mac 上打开点「下载 Nimpo.dmg」；在 iPhone 的 Safari 里打开点「安装到 iPhone」（要先登记这台 iPhone，见下面「网页直接安装」）。电脑上打开时 iPhone 版那里有二维码，用 iPhone 相机扫一下就能在手机上打开。

也可以直接用这两个链接：

- Mac 版：https://github.com/MingshanHe/Nimpo/releases/latest/download/Nimpo.dmg
- iPhone 版（给签名工具用）：https://github.com/MingshanHe/Nimpo/releases/latest/download/Nimpo-unsigned.ipa

网页和这两个链接永远指向最新一次成功的编译。编译失败时不会发布，错误显示在 Actions 那次运行页面的 Annotations 里。

仓库现在是**公开**的：别人能看到代码和下载 App，但看不到你的学习记录（在你自己的设备和 Supabase 里）和 AI 密钥（在钥匙串里）。改成私有：仓库 Settings → General → 最下面 Change visibility。私有仓库的 Mac 编译每月只有约 200 分钟免费额度（每次大约用 30 分钟），下载 Releases 也要先登录 GitHub。

## 2. 装 Mac 版

需要 macOS 14 以上。

1. 打开 `Nimpo.dmg`，把 Nimpo 拖进「应用程序」（Applications）。
2. 第一次打开会被拦（“无法验证开发者”），因为这是本机签名、不是苹果公证的 App。点「完成」，然后到 系统设置 → 隐私与安全性，往下找到 Nimpo，点「仍要打开」。或者在终端运行一次：

```bash
xattr -dr com.apple.quarantine /Applications/Nimpo.app
```

3. 重新装新版后第一次读钥匙串（登录状态、AI 密钥）时，系统可能会问一次是否允许，点「始终允许」。

也可以在这台 Mac 上自己打包（需要命令行工具 `xcode-select --install`，不需要 Xcode），自己打包的不会被拦：

```bash
scripts/build-mac-app.sh && scripts/make-dmg.sh
```

快捷键：`⌘1/⌘2/⌘3` 切换学习、练习、记录；`⌘,` 设置；`⌘↩` 继续学习。答题时 `1–4` 选答案，空格重听，`↩` 检查和继续，`Esc` 退出（进度已保存）。

## 3. 装到 iPhone 上

苹果要求装到真机上的 App 必须签名。有付费开发者会员时用 TestFlight 最省事；没有的话，用免费 Apple ID 签名的 App **7 天后会过期**，需要重新签一次（学习记录不会丢；App 在到期前 2 天会在首页提醒），方法 A、B、C 任选。

### 推荐：TestFlight（有付费开发者会员时）

设置一次以后，每次推送到 `main`，GitHub 会自动签名并上传；手机上在 TestFlight 里点「更新」就行。每个版本 90 天有效，不用开发者模式，主屏小组件也能正常显示。下面用 `<ID>` 代表你的 bundle ID。

1. **定一个 bundle ID**，比如 `com.你的名字.nimpo`。所有开发者里不能重复，定了就不要改。
2. **在苹果开发者网站注册**（developer.apple.com/account → 证书、标识符和描述文件 → 标识符）：
    1. 「+」→ App Groups → 标识符填 `group.<ID>`。
    2. 「+」→ App IDs → App → Bundle ID 选「显式」，填 `<ID>`；功能列表里勾上 App Groups → 注册。再点开这个 App ID，App Groups 旁边点「配置」，选上一步的组，保存。
    3. 同样再注册一个 `<ID>.widget`（主屏小组件），也勾上 App Groups、选同一个组。
3. **在 App Store Connect 建 App**：App →「+」→ 新建 App。平台 iOS，名称随意（App Store 里不能重名），主要语言简体中文，Bundle ID 选 `<ID>`，SKU 随便填（比如 `nimpo`）。
4. **建 API 密钥**：用户和访问 → 集成 → App Store Connect API → 团队密钥 →「+」。名称填 GitHub，访问权限选 **管理**（Admin），因为上传时要用苹果云端管理的证书签名。生成后下载 `.p8` 文件（只能下载一次），记下页面上方的 **Issuer ID** 和这把密钥的 **密钥 ID**。
5. **Team ID**：developer.apple.com/account → 会员资格详细信息里的「团队 ID」。
6. **填到 GitHub**：仓库 Settings → Secrets and variables → Actions。
    - **Secrets** 标签页，用 New repository secret 逐个添加：

      | 名称 | 内容 |
      |---|---|
      | `APPSTORE_KEY_ID` | 密钥 ID |
      | `APPSTORE_ISSUER_ID` | Issuer ID |
      | `APPSTORE_KEY_P8` | 用「文本编辑」打开 `.p8`，全部复制，包括 BEGIN 和 END 两行 |
      | `APPLE_TEAM_ID` | 团队 ID |

    - bundle ID 不用填到 GitHub：它写在 `App/project.yml` 的 `NIMPO_BUNDLE_ID`（现在是 `com.mingshanhe.nimpo`）。换成别的 bundle ID 时改那一行。
7. **跑一次**：Actions → Build → Run workflow，或者推送一次代码。成功后，这次运行页面的 Annotations 里会显示「已上传构建 N」。
8. **在手机上装**：App Store Connect → 你的 App → TestFlight → 内部测试 →「+」新建群组，把自己加进去。iPhone 上从 App Store 装 TestFlight，用同一个 Apple ID 登录，就能看到 Nimpo。上传后苹果要处理 10–30 分钟。

`.p8` 能管理你的开发者账号：只放在 GitHub Secrets 里，不要放进代码仓库（仓库是公开的）。电脑上的那份存到安全的地方，或者填完就删掉；丢了可以在 App Store Connect 里撤销后重新生成。

TestFlight 版和侧载版的 bundle ID 不同，在手机上是两个 App，本机记录不互通；登录同一个账号同步就行。

#### Mac 版也用 TestFlight

同一套设置也会把 Mac 版（App Store 沙盒版）上传到 TestFlight，只要再做一步：App Store Connect → 你的 App →「App Store」标签，左上角平台旁边点「添加平台」（Add Platform）→ 选 **macOS**。不用新建 App，也不用注册新的 bundle ID：Mac 版和 iPhone 版用同一个 `<ID>`。

装：在 Mac 上从 App Store 装 TestFlight，用同一个 Apple ID 登录，就能看到 Mac 版 Nimpo。内部测试群组里勾了「自动分发」的话，新版本两边都会自动推送。

TestFlight 版的 Mac App 在沙盒里，和 `.dmg` 版是两个 App，本机记录不互通；登录同一个账号同步就行。之后 `.dmg` 版可以删掉。

### 网页直接安装

在 iPhone 的 Safari 里打开下载网页，点「安装到 iPhone」就装好了，不用 TestFlight。前提是上面 TestFlight 的设置已经做好（GitHub 用同一把 API 密钥签名），再把这台 iPhone 登记到开发者账号里，只要做一次：

1. **找到 iPhone 的 UDID**：用数据线把 iPhone 连到 Mac，打开「访达」，左边栏点你的 iPhone（第一次要在手机上点「信任」）。在 iPhone 名字下面那行灰字（型号、容量、电池）上点几下，直到出现「UDID：」，右键 →「拷贝 UDID」。
2. **登记**：打开 developer.apple.com/account/resources/devices/add（证书、标识符和描述文件 → 设备 →「+」），平台选 iOS，设备名称随便填（比如「我的 iPhone」），设备 ID（UDID）粘贴 → 继续 → 注册。
3. **重新编译一次**：GitHub 仓库 → Actions → Build → Run workflow（或者推送一次代码）。签名时会把所有登记过的设备写进描述文件，所以登记以后要再编译一次才能装。跑完后网页上会出现「安装到 iPhone」按钮。

- 这样装的 App 和 TestFlight 装的 bundle ID 相同，是同一个 App，后装的会替换先装的，本机记录保留。
- 有效期约一年（跟着描述文件走）；每次编译都会重签，装新版就续上了。
- 网页是公开的，但只有登记过的设备能装。一个开发者账号每年最多登记 100 台 iPhone。给更多人用见下面「给别人用：TestFlight 公开链接」。
- 没登记或登记后还没重新编译时，网页上会提示怎么登记；Actions 运行页面的 Annotations 里「网页安装版」会提示没导出来，不影响其他下载。

### 给别人用：TestFlight 公开链接

网页直接安装只能装到登记过的设备上，适合自己和两三个熟人。想让更多人装，用 TestFlight 的「外部测试」公开链接：任何人点链接、装 TestFlight 就能装，不用登记设备，最多 1 万人。代价是第一个版本要过苹果的测试版审核（一般 1–2 天）。

GitHub 上传的构建已经允许外部测试（第 11 版起；更早的构建是「只限内部测试」上传的，加不进外部群组）。在 App Store Connect → 你的 App → TestFlight 里：

1. **填测试信息**：左边「测试信息」（Test Information）：
    - 「测试版 App 描述」随便写两句，比如“给中文母语者的日语口语和听力练习”；
    - 「反馈电子邮件」填你收反馈的邮箱；
    - 「Beta 版 App 审核信息」填联系人姓名、电话、邮箱；「需要登录」不勾（App 不登录也能完整使用）。
2. **建外部群组**：左边「外部测试」旁边点「+」，名字比如「公开测试」。
3. **加构建、提交审核**：进这个群组 →「构建版本」旁边「+」→ 选最新的 iOS 构建，「测试内容」写一句（比如“日语课程和复习”）→ 提交审核。Mac 版也想给别人用的话，同样把最新的 macOS 构建加进来。
4. **打开公开链接**：审核通过后，群组页面「测试员」那里点「创建公开链接」（可以设人数上限），复制链接，形如 `https://testflight.apple.com/join/XXXXXXXX`。
5. **放到下载网页上**：仓库 Settings → Secrets and variables → Actions → **Variables** 标签 → New repository variable，名称 `NIMPO_TESTFLIGHT_URL`，值粘贴链接 → 然后 Actions → Build → Run workflow。网页上 iPhone 版会多一个「用 TestFlight 安装」按钮（变成主按钮），Mac 版的「也可以用 TestFlight 装」里也会放这个链接。

之后每次的新构建：外部群组不会自动拿到，要在群组里「+」加一次（同一个版本号下，后面的构建一般很快过审）。不加的话，公开链接一直给的是群组里最新的那个构建；每个构建 90 天后过期。

给别人用之前想好这两件事：

- **同步**：别人登录用的是你的 Supabase。关掉了「Allow new users to sign up」的话，别人登录不了、不能同步，但不登录也能完整学习，记录存在他们自己的设备上。想让别人也能同步就别关注册：每个人只能看到自己的数据（行级权限），但会占用你的免费额度。
- **AI**：每个人在 设置 → AI 里填自己的密钥；你的密钥只存在你设备的钥匙串里，别人用不到。

### 方法 A：在 iPhone 上直接装（AltStore 或 SideStore）

1. 按 AltStore（altstore.io）或 SideStore（sidestore.io）的说明，先用 Mac 把它装到 iPhone 上（只需要一次）。
2. 在 iPhone 的 Safari 里打开上面的 iPhone 版链接，下载到「文件」。
3. 打开 AltStore / SideStore → My Apps → 左上角「+」→ 选刚下载的 `Nimpo-unsigned.ipa`。
4. 第一次要在 设置 → 隐私与安全性 → 开发者模式 打开开发者模式；设置 → 通用 → VPN 与设备管理 里信任你的 Apple ID。

AltStore 和 SideStore 能在 7 天到期前自动续签（AltStore 需要和装了 AltServer 的 Mac 在同一个 Wi-Fi 下）。

### 方法 B：用 Mac 装（Sideloadly）

1. 在 Mac 上下载 `Nimpo-unsigned.ipa`，iPhone 用数据线连上 Mac。
2. 打开 Sideloadly，登录你的 Apple ID，把 `.ipa` 拖进去，点 Start。
3. iPhone 上同样要打开开发者模式、信任你的 Apple ID。

方法 A 和 B 的签名工具会改写 App Group，主屏小组件可能读不到数据（显示“打开 App 学一节”），App 本身不受影响。

### 方法 C：装 Xcode 后直接装

1. 从 App Store 装 Xcode，打开一次，在 Settings → Accounts 里登录 Apple ID。
2. 生成工程：

```bash
brew install xcodegen
```

```bash
cd App && xcodegen generate && open Nimpo.xcodeproj
```

3. 打开 `App/project.yml`，把 `NIMPO_BUNDLE_ID` 改成你自己的（比如 `com.你的名字.nimpo`，免费账号要求全球唯一），`DEVELOPMENT_TEAM` 填你的 Team ID，再运行一次 `xcodegen generate`。
4. 选 `Nimpo-iOS`，目标选你的 iPhone，点运行。小组件只有这种方法一定能读到数据。

### 检查更新

App 里 设置 → 更新 可以看到当前是第几版，打开「自动检查更新」后（默认打开），每次打开 App 会去下载网页上的 `version.json` 看有没有新版本，有就弹提醒；也可以随时点「检查更新」（Mac 菜单栏 Nimpo → 检查更新…）。每台设备单独设置，不随账号同步。

| 怎么装的 | 点更新后 |
|---|---|
| Mac：下载网页的 .dmg | 自动下载新的 .dmg，Nimpo 退出、换成新版本、重新打开 |
| iPhone：下载网页直接安装 | 系统弹窗问要不要安装，点「安装」 |
| TestFlight、App Store（iPhone / Mac） | App 里不检查：由 TestFlight / App Store 推送更新（App Store 不允许 App 自己更新，审核时装的也是这一种，所以 TestFlight 版也一样） |
| 签名工具侧载、Xcode 直接装 | 打开下载网页，自己重新签名安装 |

- 学习记录不受影响；更新前会先把没同步的记录推上去。
- Mac 自动替换不了时（Nimpo 不在「应用程序」里、不是管理员账号，或者系统没允许 Nimpo 修改 App），会打开新版本的 .dmg，把 Nimpo 拖进「应用程序」替换就行。也可以在 系统设置 → 隐私与安全性 → App 管理 里允许 Nimpo。
- 本机用 `scripts/build-mac-app.sh` 打的 Mac 版，构建号是日期时间，不会提示更新。
- 换了 GitHub 用户名或仓库名，要改 `App/project.yml` 里的 `NIMPO_UPDATE_FEED`。

## 4. 同步服务器（可选，iPhone 和 Mac 同步用）

用 Supabase 的免费额度，一个人用绰绰有余。数据存在**你自己的** Supabase 项目里。

1. 在 supabase.com 注册，新建项目，地区选离你近的（东京或新加坡）。
2. **建表**：左边 SQL Editor → New query → 把 `supabase/schema.sql` 整个粘进去 → Run。可以重复运行。
3. **邮箱验证码**：Authentication → Emails（邮件模板）。把 *Magic Link* 和 *Confirm signup* 两个模板的正文里加上 `{{ .Token }}`，例如：

   ```html
   <p>Nimpo 登录验证码：<strong>{{ .Token }}</strong>，10 分钟内有效。</p>
   ```

   App 里输入邮箱 → 收到 6 位数 → 输入就登录了。
4. **回调地址**：Authentication → URL Configuration → Redirect URLs 加上 `nimpo://login-callback`。
5. **Google 登录**（可选）：
   - 在 Google Cloud Console 新建 OAuth 客户端，类型选「Web 应用」；
   - 「已获授权的重定向 URI」填 `https://你的项目.supabase.co/auth/v1/callback`；
   - 把客户端 ID 和密钥填到 Supabase 的 Authentication → Providers → Google，打开。
6. **通过 Apple 登录**（上 App Store 必须有：用了 Google 登录就要同时提供，审核指南 4.8）：
   - Supabase 的 Authentication → Providers → Apple，打开；*Client IDs* 填 App 的 bundle ID（`com.mingshanhe.nimpo`），*Secret Key* 留空（App 里用的是系统原生登录，不需要）；
   - 苹果开发者网站 → Identifiers → 这个 bundle ID，确认勾了 *Sign In with Apple*（GitHub 编译上传时一般会自动勾上）。
   - Mac 下载版和侧载版的签名里没有这项权限，登录页不显示这个按钮。
7. **只给自己用**：用 App 登录一次（建好你的账号）后，到 Authentication → Settings（Sign In / Providers）关掉「Allow new users to sign up」。这样别人拿到地址也注册不了。**上 App Store 后不要关**，不然新用户登录不了。
8. **填到 App 里**：Project Settings → API 里复制 *Project URL* 和 *anon public* key（anon key 本来就是公开的，数据靠行级权限保护）。两种填法：
   - 在两台设备的 App 里：设置 → 账号和同步 → 同步服务器，粘贴保存；
   - 或者放进 GitHub 仓库的 Settings → Secrets and variables → Actions，新建 `NIMPO_SUPABASE_URL` 和 `NIMPO_SUPABASE_ANON_KEY`，之后 GitHub 编译出来的 App 自带这两项。
   - **TestFlight / App Store 版只能用第二种**：这两项没设的话，商店版里不显示登录和同步（用户没法自己填服务器）。

**同步怎么工作**：学完一节、改了设置几秒后自动同步；iPhone 切回前台、切到后台时也会同步。作答记录和学习记录两边合并（不会丢），卡片和设置以后改的为准。第一次登录时如果这台设备和账号里都有记录，会问「合并」还是「用账号里的替换本机」；替换前会自动存一份快照。

## 5. AI（可选）

设置 → AI → 打开，粘贴 API 密钥，点「测试连接」。

- 密钥在 Claude Console（console.anthropic.com）的 API Keys 里创建。只存在这台设备的钥匙串里，不同步，所以 iPhone 和 Mac 各填一次。
- 默认模型：错题讲解和随手记用 `claude-haiku-5-5`，情景陪练用 `claude-sonnet-5-5`，每周分析用 `claude-opus-5-5`；在「高级」里可以改。
- 用官方地址时，Sonnet 5.5 和 Opus 5.5 的请求开了**服务端兜底**（`fallbacks: "default"`）：安全分类器拒答时由服务器自动换模型重试一次。
- 也支持 OpenAI 兼容接口（服务选「OpenAI 兼容接口」，填接口地址和模型名）。
- AI 只拿到需要的内容：讲解时是那一道题；每周分析只发汇总数据，不发原始记录；AI 的建议要先过硬规则（比如每天新句子只能在 3–12 句之间、复习正确率低于 80% 时减半）才会生效。

## 6. 改课程内容

课程在 `Content/` 里编辑（格式见 `Content/README.md`），然后：

```bash
python3 tools/course.py validate
```

```bash
python3 tools/course.py build
```

新加的句子要合成音频（需要 `uv`）：

```bash
uv run --no-project --with edge-tts python tools/course.py audio
```

改完跑一遍自检：

```bash
swift run NimpoChecks
```

## 7. 数据在哪里

- Mac：`~/Library/Application Support/Nimpo/`（`nimpo.sqlite` 是全部记录，`snapshots/` 是自动快照，最多 10 份）。
- iPhone：App Group 容器里（小组件也读这里）。
- 设置 → 数据：导出备份（一个 JSON 文件）、导入（合并或替换）、删除账号和云端数据。没登录时，超过 7 天没导出会在首页提醒备份。

## 8. 已知限制

- 旧的小程序版本的学习记录**不能导入**（引擎是重写的，记录格式不同）。
- 免费 Apple ID 签名 7 天过期，需要重签；AltStore / SideStore 可以自动续签。
- 开口题用系统的日语语音识别；设备支持时只在本机识别，不支持时会经过 Apple 的服务器。不方便出声时可以在设置里关掉开口题。
