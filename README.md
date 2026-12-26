# CodeBuddy Credits for Zeron

在 CodeBuddy 主对话和新建对话的输入框下方查看模型的 **Credit 倍率**。点开倍率菜单，搜索模型、按倍率排序，或在首条消息发送前选择默认模型。

[下载签名插件](https://github.com/HibernalGlow/zeron-codebuddy-credits/releases/latest) · [查看插件源码](plugin/) · [测试](tests/)

## 安装

1. 在 [Releases](https://github.com/HibernalGlow/zeron-codebuddy-credits/releases/latest) 下载 `.zeron-plugin` 文件。
2. 在 Zeron 中打开 **设置 → 插件 → 安装**，选择文件并检查权限。也可直接粘贴上面的 Release 链接。
3. 打开已有 CodeBuddy Code（ACP）主对话，或点击新建对话。在输入框和原生工具栏之间找到 **Credit**。

也可以在 Zeron 的智能体终端中运行以下命令，然后在设置里授权。

```sh
zeron tool call install_plugin '{"url":"https://github.com/HibernalGlow/zeron-codebuddy-credits/releases/latest"}'
```

## 其他插件

Heartbeat 和 Message Fork 也已收进本仓库，可在 [Zeron 插件合集说明](PLUGINS.md) 中分别安装。

## 如何读倍率

例如，两个同名的 Hy4.1 flash 可以分别显示为 `免费 ×0.00` 和 `付费 ×0.03`。菜单会显示同名模型各自的 ID，选择时也使用 ID。示例仅用于说明，实际倍率取自当前设备的模型目录。

- 默认按倍率升序排列，菜单底部可切换顺序。再次打开菜单时保留选择。
- 目录缺失倍率或格式无法识别时显示「未知」，始终排在最后。
- 进入对话、展开菜单时查询目录，窗口可见时每五分钟刷新一次。可在菜单底部手动刷新。
- 已有会话里的选择只影响当前对话的下一轮。新建对话里的选择会更改当前 Zeron 窗口的 CodeBuddy 默认模型，直到再次选择其他模型。两种操作都不会自动发送消息。

插件展示 Zeron 目录中的倍率。实际扣费以 CodeBuddy 的账单为准。插件不计算单次费用或账户余额。

## 兼容性与权限

在 macOS 的 Zeron 0.3.39、CodeBuddy Code 2.192.0 上开发。需要已接入的 `acp.codebuddy-code` 和提供 `#composer-toolbar` 的界面模板。侧边对话中不显示此菜单。新建对话会显示 CodeBuddy 模型选择器，选择后通过 Zeron 的窗口级默认模型接口影响下一次新建的 CodeBuddy 会话。

- `ui.add` 在原生工具栏上方添加一个独立菜单。
- `sessions.read` 获取对话所在设备，向该设备查询目录。
- `models.read` 读取当前模型并监听变更。`models.set` 在用户选择时切换模型。
- `commands` 允许运行 `zeron`。这是一项功能广泛的权限。本版只运行固定的 `zeron mcp`，通过标准输入调用 `list_models`，读取模型的 `description`。插件无需聊天正文、API 密钥或单独的网络权限。

如果显示「倍率暂不可用」，请确认 CodeBuddy 已连接、Zeron 可运行 `zeron` 命令，再点「刷新倍率」。插件也会尝试通过 SDK 读取带描述的目录。若当前模板没有工具栏挂载点，可切换到 Zeron 默认模板。

## 开发与验证

`plugin/` 是完整签名目录，包含 Zeron 生成的 `zeron.luau` SDK。修改后需使用自己的 Zeron 签名重新打包。测试使用 Luau CLI，无需登录或调用付费模型。

```sh
luau-compile --null plugin/*.luau tests/*.luau
luau tests/catalog.luau tests/controller.luau
zeron plugin verify plugin
```

## English

Download the signed asset from [Releases](https://github.com/HibernalGlow/zeron-codebuddy-credits/releases/latest) and open **Settings → Plugins → Install** in Zeron. In an existing CodeBuddy ACP main chat or a new chat, click **Credit** to search models, sort by multiplier, or choose the new chat default. The plugin reads catalog descriptions via `zeron mcp`. Missing rates are marked unknown. Check CodeBuddy for actual charges.
