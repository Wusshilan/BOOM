<p align="center">
  <img src="website/assets/boom-icon.png" alt="BOOM! 应用图标" width="112" height="112" />
</p>

<h1 align="center">BOOM!</h1>

<p align="center">
  <strong>为 macOS 打造的本地漫画阅读器</strong><br />
  把漫画整理成自己的书库，像翻纸书一样读。
</p>

<p align="center">
  <a href="https://github.com/Wusshilan/BOOM/releases/download/v0.1.8/BOOM-0.1.8-macOS-arm64.dmg"><img alt="下载 macOS 安装包" src="https://img.shields.io/badge/Download-macOS-0676D9?style=for-the-badge&amp;logo=apple&amp;logoColor=white" /></a>
  <a href="https://github.com/Wusshilan/BOOM/releases/tag/v0.1.8"><img alt="查看 v0.1.8 发布说明" src="https://img.shields.io/badge/Release-v0.1.8-24292F?style=for-the-badge&amp;logo=github&amp;logoColor=white" /></a>
</p>

<p align="center">
  macOS 26+ · Apple 芯片 · CBZ / CBR / PDF / 漫画 EPUB / 图片文件夹
</p>

<p align="center">
  <a href="https://boom.fontsopen.com/">官网</a> · <a href="#实机截图">实机截图</a> · <a href="#安装">安装说明</a> · <a href="#从源码运行">从源码运行</a> · <a href="https://github.com/Wusshilan/BOOM/issues">问题反馈</a>
</p>

## 实机截图

<p align="center">
  <a href="website/assets/shots/reader.jpg"><img src="website/assets/shots/reader.jpg" alt="BOOM! 阅读器，展示双页漫画、顶部工具栏与阅读进度条" width="100%" /></a><br />
  <sub><strong>阅读器</strong> · 双页展开、纸张纹理与页码导航</sub>
</p>

<table>
  <tr>
    <td width="50%" align="center">
      <a href="website/assets/shots/shelf.jpg"><img src="website/assets/shots/shelf.jpg" alt="BOOM! 书库的封面网格" /></a><br />
      <sub><strong>书库</strong> · 封面网格、分组与排序</sub>
    </td>
    <td width="50%" align="center">
      <a href="website/assets/shots/home.jpg"><img src="website/assets/shots/home.jpg" alt="BOOM! 首页的继续阅读、最近入库和阅读统计" /></a><br />
      <sub><strong>首页</strong> · 继续阅读、最近入库与阅读统计</sub>
    </td>
  </tr>
</table>

## 阅读体验

- **按作品设定读法**。在单页、双页和连续竖滚之间切换，独立设置翻页方向。双页模式可让封面单独显示，也可让横页完整展开。
- **用触控板翻页和缩放**。拖动页角体验仿真翻页，捏合或双击时围绕操作位置缩放。也可以自定义纸张纹理、纸色和黑白漫效果。
- **回到想看的那一页**。用卷册目录、缩略图和书签跳转，长按页面再拖动，可以先预览目标页。BOOM! 会记住上次的位置，读完一卷也能接着读下一卷。

## 书库与阅读记录

- **拖入即入库**。导入本地压缩包、PDF、漫画 EPUB 或图片文件夹。可以把多个卷册合成一部作品，也可以往已有作品追加卷册、调整阅读顺序。
- **按自己的方式找书**。在封面网格和列表之间切换，按分组筛选，或搜书名、原名和作者。联网后可匹配作品资料、封面和首发来源。
- **回看阅读记录**。从首页继续阅读，查看最近入库、阅读历史、时长和热力图。
- **连接自己的 WebDAV**。从 WebDAV 导入漫画，或通过 WebDAV 同步书库。本机文件可以离线阅读。

## 安装

**系统要求**为搭载 Apple 芯片的 Mac，运行 macOS 26 或更高版本。

1. 下载 [BOOM-0.1.8-macOS-arm64.dmg](https://github.com/Wusshilan/BOOM/releases/download/v0.1.8/BOOM-0.1.8-macOS-arm64.dmg)。
2. 打开磁盘映像，将 `BOOM!.app` 拖到「应用程序」。
3. 打开 BOOM!，把漫画文件或文件夹拖进窗口，选好入库方式即可开始阅读。

此版本使用临时签名，未经 Apple 公证，首次启动可能出现开发者验证提示。更新内容和安装包校验值见 [v0.1.8 发布说明](https://github.com/Wusshilan/BOOM/releases/tag/v0.1.8)。

## 从源码运行

项目使用 SwiftUI、AppKit 和 Metal。请使用带有 macOS 26 或更新 SDK 的 Xcode。

```sh
git clone https://github.com/Wusshilan/BOOM.git
cd BOOM
open BOOM.xcodeproj
```

在 Xcode 中选择 `BOOM` 方案和 `My Mac`，按 `⌘R` 运行。
