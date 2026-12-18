<div align="center">

<img src="https://raw.githubusercontent.com/NEKOparapa/purin-desktop/main/public/app-icon.png" width="96" alt="Purin Mobile Logo" />

# Purin Mobile

**随身同行的个人 AI 执事，连接你的移动数字生活**

走出书房，对话依然自然延续——扫码一秒配对，桥接 iOS 与 Android 原生应用生态，陪伴你的日常出行与生活节拍。

<p>
  <a href="https://github.com/NEKOparapa/purin-mobile/releases/latest">
    <img src="https://img.shields.io/github/v/release/NEKOparapa/purin-mobile?style=flat-square&label=Latest%20Release&color=EA580C" alt="Latest Release" />
  </a>
  <img src="https://img.shields.io/badge/Android-APK%20Direct-18181B?style=flat-square&logo=android" alt="Android" />
  <img src="https://img.shields.io/badge/iOS-iPhone-18181B?style=flat-square&logo=apple" alt="iOS" />
  <img src="https://img.shields.io/badge/Stack-Flutter%20%C2%B7%20Dart-18181B?style=flat-square&logo=flutter" alt="Flutter" />
</p>

<p>
  <a href="https://github.com/NEKOparapa/purin-mobile/releases/latest/download/Purin-android.apk"><b>⬇️ 下载 Android 最新安装包 (APK)</b></a> ·
  <a href="https://github.com/NEKOparapa/purin-mobile/releases/latest">查看全部发行版</a>
</p>

<p>
  <a href="https://github.com/NEKOparapa/Purin">🧠 Purin 核心大脑</a> ·
  <a href="https://github.com/NEKOparapa/purin-desktop">💻 Desktop 桌面端</a> ·
  <b>📱 Mobile 移动端</b> ·
  <a href="https://github.com/NEKOparapa/purin-esp32">📟 ESP32 墨水屏终端</a>
</p>

</div>

---

## ✨ 核心体验

**Purin Mobile** 是 [Purin](https://github.com/NEKOparapa/Purin) 的跨平台移动客户端。打开即进入持久会话，不仅能随时随地与你的 AI 执事交谈，还能将手机上的原生应用能力安全地接入同一套记忆与调度体系。

<div align="center">
  <img src="./assets/mascot/idle.webp" width="56" alt="待机" />
  &nbsp;&nbsp;&nbsp;
  <img src="./assets/mascot/listening.webp" width="56" alt="倾听" />
  &nbsp;&nbsp;&nbsp;
  <img src="./assets/mascot/thinking.webp" width="56" alt="思考" />
  &nbsp;&nbsp;&nbsp;
  <img src="./assets/mascot/speaking.webp" width="56" alt="回应" />
  <br />
  <sub>待机 · 倾听 · 思考 · 回应 —— 时刻在线的掌上小猫执事</sub>
</div>

<br />

<table>
  <tr>
    <td width="50%" valign="top">
      <h3>💬 跨端无缝的随身会话</h3>
      <p>出门在外也能无缝接续桌面端未聊完的话题。支持<b>一键录音转文字、相机/相册图片与多格式文档投递</b>；弱网环境下自动守护草稿，支持原消息无损重试。</p>
    </td>
    <td width="50%" valign="top">
      <h3>🍎 iPhone 原生生态连接器</h3>
      <p>在 iOS 上按需开启 <b>Apple 日历、提醒事项、通讯录、照片检索、Apple Music 播放控制、Apple Health 健康汇总</b>（步数/睡眠/锻炼确认分享）及单次定位。</p>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <h3>🤖 Android 八大系统能力</h3>
      <p>在 Android 上内置<b>闹钟与倒计时、系统日历、通讯录、授权目录文件浏览与读取、当前通知栏、短信检索、屏幕使用时间统计</b>与即时位置工具。</p>
    </td>
    <td width="50%" valign="top">
      <h3>📍 生活脉络感知与「为你」</h3>
      <p>左上角<b>「为你」</b>展示已备好的资料和跟进事项，右上角可查看归档。定时提醒通过聊天卡片和系统通知送达。可选开启移动足迹定位与应用活动感知，断网本地暂存、联网自动续传，让执事懂得你的生活节奏。</p>
    </td>
  </tr>
</table>

### 更多贴心细节

- **安全可靠的凭据托管**：配对凭据自动存入 **iOS 钥匙串（Keychain）** 或 **Android 安全存储**，所有系统连接器默认关闭，由你逐项按需授权。
- **开箱即用的话题启发**：首页内置轻巧的起草快捷入口（「聊聊今天」「想想晚饭」），不知道从何说起时也能轻松开场。
- **明暗随心 & 应用内更新**：支持跟随系统、浅色与深色模式；Android 客户端支持应用内校验摘要并一键下载覆盖升级。

---

## 🚀 扫码一秒配对

1. **安装应用**：Android 设备直接下载安装 [Purin-android.apk](https://github.com/NEKOparapa/purin-mobile/releases/latest/download/Purin-android.apk)；iOS 设备通过 Xcode / TestFlight 安装。
2. **生成二维码**：在 Purin 后端 Web 管理面板进入 **「设备 → 添加设备」**。
3. **扫码即连**：打开手机端 **「设置 → 连接」**，点击扫码图标对准屏幕二维码，即可同步历史对话与「为你」中的资料。

---

## 🛠️ 本地开发与构建

环境要求：**Flutter 3.44+** / **Dart 3.12+**。

```bash
# 获取依赖并运行到已连接设备
flutter pub get
flutter run

# 构建 Android 安装包 / iOS 模拟器包
flutter build apk
flutter build ios --simulator
```

---

<div align="center">
  <sub>Part of the <a href="https://github.com/NEKOparapa/Purin">Purin</a> Ecosystem · 把懂你的数字执事装进口袋，陪你走过日常街角。</sub>
</div>
