# Codex

## 连接和登录

安装 Codex CLI 后，点 Codex 区的「启用专用配置并登录…」即可由应用创建并保存专用目录、检查登录，并在需要时打开默认浏览器授权。页面显示「专用配置已登录」后，再点「切换后端」。已有专用配置可直接点「在浏览器登录…」或检查状态；登录不会自动切换后端，也不会触发聊天请求。授权由 Codex CLI 完成，文件凭据由 CLI 保存在 `~/.config/bubble-chat/codex-profile`，不改动终端的配置、MCP 或登录。

「高级设置」可指定 `codexPath`、`codexHome`、`codexModel`。自定义配置目录可继续使用，留空时仍由 Codex CLI 自行解析。专用登录入口不会向自定义目录写入凭据；专用目录可添加自己的模型、网络搜索或 MCP 配置，应用不会覆盖。

## 会话与权限

使用 App Server 和临时线程；候选连接导入当前会话成功后才切换。常规审批为工作区沙箱，完全访问仅用于前台；后台不继承前台工具权限。详见[共同约定](./index.md)。

## 实现与验证

`CodexChatAdapter` 和 `CodexSetup` 分别实现连接和专用配置；回归见 `AgentAdapterTests`、`CodexSetupTests`。
