<p align="center"><img src="website/assets/boom-icon.png" alt="BOOM! 应用图标" width="100" height="100" /></p>
<h1 align="center">BOOM!</h1>
<p align="center"><strong>为 macOS 打造的本地漫画阅读器</strong><br />扫码传书、按卷整理、像翻纸书一样读。</p>
<p align="center">
  <a href="https://github.com/Wusshilan/BOOM/releases/download/v0.2.0/BOOM-0.2.0-macOS-arm64.dmg"><img alt="下载 BOOM! 0.2.0" src="https://img.shields.io/badge/Download-v0.2.0-163EC7?style=for-the-badge&amp;logo=apple&amp;logoColor=white" /></a>
  <a href="https://boom.fontsopen.com/"><img alt="官方网站" src="https://img.shields.io/badge/Website-BOOM!-232B3A?style=for-the-badge" /></a>
</p>
<p align="center">macOS 26+ · Apple 芯片 · CBZ / CBR / PDF / 漫画 EPUB / 图片文件夹</p>
<p align="center"><a href="CHANGELOG.md">更新日志</a> · <a href="#安装">安装</a> · <a href="#从源码运行">从源码运行</a> · <a href="https://github.com/Wusshilan/BOOM/issues">问题反馈</a></p>

## 0.2.0 有什么新东西

- **漫画海报墙**。首次打开时，点击或拖动海报探索书库、阅读器和首页，点开实机界面后继续设置。随时可从「帮助 → 开始引导…」重看。
- **局域网传书**。在 Mac 菜单栏里选择「文件 → 局域网传书…」。同一局域网的手机扫码或用电脑浏览器打开链接，上传后在 Mac 确认入库。
- **逐页想法与阅读统计**。从页面菜单或工具栏记录当前页的想法。在作品详情查看阅读统计，从首页找回上次的进度。
- **五种界面语言**。「设置 → 通用」支持简体中文、繁體中文、English、日本語、한국어和跟随系统。

## 实机界面

<p align="center"><a href="website/assets/shots/reader.jpg"><img src="website/assets/shots/reader.jpg" alt="双页阅读器、工具栏与进度条" width="100%" /></a></p>
<table>
  <tr>
    <td width="50%" align="center"><a href="website/assets/shots/shelf.jpg"><img src="website/assets/shots/shelf.jpg" alt="漫画封面书库与分组栏" /></a><br /><strong>书库</strong> · 分组、排序与卷册</td>
    <td width="50%" align="center"><a href="website/assets/shots/home.jpg"><img src="website/assets/shots/home.jpg" alt="首页的继续阅读、最近入库和阅读统计" /></a><br /><strong>首页</strong> · 进度、入库与统计</td>
  </tr>
</table>

海报墙封面来源为 VIZ Media 出版页上的[《航海王》第 1 卷](https://www.viz.com/manga-books/manga/one-piece-volume-1-0/product/139)、[《龙珠》第 1 卷](https://www.viz.com/manga-books/manga/dragon-ball-volume-1-0/product/104)和[《电锯人》第 1 卷](https://www.viz.com/manga-books/manga/chainsaw-man-volume-1-0/product/6419/paperback)。

## 书库与阅读

- **导入与整理**。拖入压缩包、PDF、漫画 EPUB 或散图文件夹，按作品合并、追加或重排卷册。支持封面网格、列表、分组和拼音搜索，也可联网匹配作者、封面和首发来源。
- **按作品选读法**。单页、双页、自动布局或连续竖滚。支持横向和纵向翻页、仿真卷页、触控板缩放、纸纹、纸色和黑白漫效果。
- **跳到想看的那一页**。使用卷册目录、页码标记、缩略图、书签和跳页撤销。可以设定自动翻页间隔，也可以跨卷续读。
- **本地阅读与 WebDAV**。本机文件可离线读，BOOM! 保存阅读进度、书签和想法。也可从自己的 WebDAV 导入或同步书库。

## 安装

1. 下载 [BOOM! 0.2.0 macOS 安装包](https://github.com/Wusshilan/BOOM/releases/download/v0.2.0/BOOM-0.2.0-macOS-arm64.dmg)。
2. 打开 DMG，将 BOOM! 拖到「应用程序」。
3. 打开 BOOM!，探索海报墙后设置默认读法。导入本地漫画，或稍后再添加。

安装包采用临时签名，未经 Apple 公证。首次打开时 macOS 可能提示验证开发者。安装包校验值见 [v0.2.0 发布说明](https://github.com/Wusshilan/BOOM/releases/tag/v0.2.0)。

## 从源码运行

使用带有 macOS 26 或更新 SDK 的 Xcode。项目使用 SwiftUI、AppKit 和 Metal。

~~~sh
git clone https://github.com/Wusshilan/BOOM.git
cd BOOM
open BOOM.xcodeproj
~~~

在 Xcode 中选择 BOOM 方案和 My Mac，按 ⌘R 运行。
