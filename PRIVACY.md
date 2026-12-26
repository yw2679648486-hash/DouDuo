# 抖多隐私说明 / Privacy Policy

更新日期：2026-11-28

抖多是一个开源的第三方视频客户端，**与抖音、北京字节跳动科技有限公司没有任何关联**，仅供个人学习使用。

## 平时不收集任何数据

- 平时抖多不收集、不上传、不出售你的任何个人信息、使用记录或设备信息。
- App 内没有广告 SDK、统计 SDK 或第三方追踪。

## 只有你主动提交问题时才发送

在「设置 → 问题反馈」里点「提交」时，下面这些内容会发到开发者的反馈服务（oneduo.app，内容只有开发者能看到，不公开）：

- 你写的问题描述，和你选的截图 / 视频（视频超过 10MB 先在手机上压缩，压缩时去掉拍摄地点等元数据）；
- 机型、系统版本、抖多版本（页面上已填好、可以改）；
- 打开「附带操作日志」时：App 最近的操作和播放记录（约 1MB），其中的抖音昵称会先在手机上换成代号；不包含账号密码和登录 Cookie。不想发可以关掉这个开关。

提交后手机本机会保存一个编号和查询码，用来在「我的反馈」里查看处理进度。录屏在开发者处理完后 90 天内删除。

## 数据去了哪里

- 你在 App 内登录的抖音账号，登录态（Cookie）只保存在**你手机本机**的系统网页存储里，由抖音网页版直接处理。
- 浏览推荐、点赞、收藏、评论、弹幕、观看记录等请求，都是**从你的手机直接发给抖音**，适用抖音自己的隐私政策：https://www.douyin.com/agreements/?id=6773901168964798477
- 「本地推荐」用的喜好记录（看过的分类、图文种类、话题、作者各喜欢多少）只保存在本机，按账号分开，不上传；可在「设置 → 我的喜好」清空。
- 「推荐里放图文」不够时，会按你喜欢的图文种类和话题，用你登录的账号向抖音搜索几次（一天最多 12 次），搜索词会发给抖音；把它设成「不放」就不搜。
- 「推荐效果统计」记录推荐里每条视频的分类、话题、长短、看了多久、点没点赞、不感兴趣的原因、提问页的回答和当时为什么挑中它、画面竖横、排进来时开着哪些推荐设置，只保存在本机，最多 3000 条，不自动上传；只有你自己点「导出统计」才会生成文件（还带有你对各种类型的喜好和推荐设置），里面没有标题、作者名和账号。可在该页清空。
- 「登录诊断记录」只保存在本机，最多 200 条：时间、版本、接口代号、状态码、本机有没有登录信息（有没有变）、怎么判断的。不记账号、昵称、登录信息、网址和接口原文，不自动上传；只有你自己点「导出记录」才会生成文件，可在该页清空。
- 「手机端推荐（匿名实验）」默认关闭，关着时不发任何请求。打开后向 `aweme.snssdk.com/aweme/v1/feed/` 读取公开内容：不带登录 Cookie、账号、设备编号，如实标明是第三方客户端；一天最多 30 次。服务方仍能看到来源 IP。这些内容不记进喜好，观看情况也不上报给你的抖音账号；播放时向抖音的视频服务器取视频。
- 预缓存的视频、浏览进度只保存在本机，可在系统设置里删除 App 清除。

## 国内发布地

- 随作品信息默认显示，优先使用作品已有的地区字段；已展示或懒加载的相邻作品、推荐流后面两条缺失有效国内地区时，向 `aweme.snssdk.com/aweme/v1/feed/` 发送作品 ID 补查，不携带登录 Cookie 或账号凭据。服务方仍能看到正常网络请求的来源 IP。
- 只使用与请求作品 ID 完全匹配的作品 `city` / `region` 字段，不读取作者资料、POI、评论位置，不调用设备定位。它不等同于平台展示的 IP 属地或实时位置；海外及缺失值显示未知。
- 仅在本机缓存作品 ID、地区码、国家码和查询/重试时间，最多 512 条；已知地区 7 天后重新查询，无地区 5 分钟、失败 1 分钟后可重试。推荐换条时替换过期的待预查队列，已经发出的请求会在超时内结束；不记录或缓存该接口返回的完整内容、账号数据或媒体。
- 地区缓存位于 App 的系统 Caches 目录，可被系统回收。

## 权限

- **添加到相册**：仅在你点「保存」时，把视频/图集写入相册。

## 联系

问题或建议请在 GitHub 提 Issue：https://github.com/81199000/DouDuo/issues

---

DouDuo does not collect, store or share personal data in normal use. Only when you tap Submit in Settings → Report a Problem are your description, chosen screenshots/video (location metadata removed), device model, OS and app version, and optionally a recent activity log (Douyin nicknames replaced with placeholders, no credentials) sent to the developer's private feedback service at oneduo.app. Account sign-in and all content requests go directly from your device to Douyin and are governed by Douyin's own privacy policy. Saved-to-Photos is used only when you tap Save.

Domestic publication regions are displayed by default. Missing metadata for displayed works, lazily mounted neighbours and the next two recommendations is fetched directly from aweme.snssdk.com using the work ID, without login cookies or credentials. Only a bounded local region cache is retained. The service receives the normal network source IP. These work fields are not verified IP attribution or real-time location.
