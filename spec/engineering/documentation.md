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

## 部署交接

站点根目录使用默认 `DOCS_BASE=/`。发布到子路径时用实际带前后斜杠的前缀重新构建，例如：

```sh
DOCS_BASE=/bubble-chat/ npm --prefix spec run build
```

部署 `spec/.vitepress/dist/` 的内容，而非仓库或 `spec/` 源目录。发布前检查输出文件、图像和搜索索引的内容，核对访问范围；隐藏导航、排除草稿模式不等于访问控制。没有默认发布平台、凭证或自动部署；本地构建不会上线。
