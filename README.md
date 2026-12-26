# BOOM!

BOOM! 是一款本地优先的 macOS 漫画阅读器。把漫画文件或图片文件夹拖进书库，按作品整理卷册，再从上次读到的那一页继续。

![BOOM! 的双页阅读界面](website/assets/shots/reader.jpg)

[查看书库截图](website/assets/shots/shelf.jpg) · [查看首页截图](website/assets/shots/home.jpg) · [反馈问题](https://github.com/Wusshilan/BOOM/issues)

## 功能

- **导入漫画**。支持 CBZ、CBR、PDF、漫画 EPUB 和图片文件夹。
- **整理书库**。把同一作品的卷册归在一起，使用封面网格或列表浏览，也可以按分组筛选、搜索书名或作者。
- **自定义阅读**。支持单页、双页和连续竖滚，可切换从左到右或从右到左的翻页方向，也可开启仿真翻页和纸张纹理。
- **继续阅读**。自动保存阅读进度，支持页面书签、缩略图跳页和阅读历史。
- **连接 WebDAV**。从自己的 WebDAV 书源导入漫画，也可通过 WebDAV 同步书库。

## 安装与运行

运行需要 **macOS 26 或更高版本**。目前安装包待发布，可关注 [GitHub Releases](https://github.com/Wusshilan/BOOM/releases)，也可以从源码运行。

1. 克隆仓库。

   ```sh
   git clone https://github.com/Wusshilan/BOOM.git
   cd BOOM
   ```

2. 用支持 macOS 26 SDK 的 Xcode 打开 `BOOM.xcodeproj`，选择 `BOOM` 方案和 `My Mac`，按 `⌘R` 运行。
3. 打开应用后，把漫画文件或文件夹拖入窗口。选择单独入库、合为一部作品，或按文件夹归组。
