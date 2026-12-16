# MiniMax MCode

## 配置、会话与权限

使用系统已安装的 `mcode acp`，沿用 CLI 的模型和认证设置；若采用 Token Plan 且尚未登录，先在终端运行 `mcode login`。首次发送时附带当前 Bubble 会话的完整角色标记历史，不重放工具。常规审批和完全访问由 ACP 在当前进程中确认；不支持的交互不会自动同意。当前不为 MCode 启用后台独立模型请求：尚未使用能验证为无工具模式的入口，不会回退到其他 CLI。

## 实现与验证

`MCodeChatAdapter` 使用 ACP；回归见 `MCodeIntegrationTests`，使用临时目录和回环模型验证，不修改日常登录配置。
