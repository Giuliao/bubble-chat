# 文档维护与发布

## 一份源，两种入口

根 README 负责快速上手与导航。`spec/index.md` 以及 `features/`、`agents/`、`engineering/` 是规格的 Markdown 源；相对链接在 Git 和 VitePress 中都可用，不另维护网站文案。仓库级开发约定位于构建根之外，不发布到站点。

新增规格时说明「入口与概述 → 行为与默认值 → 例外与边界 → 实现与验证」。交代权限、落盘、模型调用或辅助功能等实际边界；不适用的节可以略去。新增页面同时更新规格索引和侧边栏。示例图放在 `assets/`，使用相对路径、替代文字和可重现的素材；不要加入真实日志、聊天截图或账号数据。

## 本地构建与预览

需要 Node.js 22+。在仓库根目录运行：

```sh
npm --prefix spec ci
npm --prefix spec run dev
```

开发服务会打印预览地址；站点包含本地全文检索，支持中文分词，不需搜索服务。构建与最终预览：

```sh
npm --prefix spec run build
npm --prefix spec run preview
```

构建会校验 Markdown 内链。静态文件产出至 `spec/.vitepress/dist/`，预览服务读取这份产物。不要用 `file://` 直接打开生成的页面。

## 站点图标

站点导航栏和浏览器标签页固定使用冷色默认图标。两款原稿分别为 `Assets/BubbleArtwork.png`（冷色）和 `Assets/BubbleArtworkWarm.png`（暖色）。修改任一原稿后，在仓库根目录运行以下命令，同时刷新 SwiftPM 和打包 App 共用的两套多分辨率 ICNS，以及站点的 64 × 64 PNG：

```sh
sh scripts/update-icons.sh
```

## GitHub Pages

`main` 上的 `spec/` 或 Pages 工作流有变更时，GitHub Actions 会构建并部署到 [规格站](https://giuliao.github.io/bubble-chat/)；也可在 Actions 手动运行「Publish specs to GitHub Pages」。仓库的 Pages 发布源必须选 **GitHub Actions**。工作流从 Pages 读取站点子路径，只上传 `spec/.vitepress/dist/`。本地构建不会上线。

本地可用 `DOCS_BASE=/bubble-chat/ npm --prefix spec run build` 检查项目站子路径。发布前检查输出文件、图像和搜索索引；站点公开，隐藏导航和排除草稿并不能保护敏感内容。
