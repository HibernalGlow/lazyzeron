# Zeron 插件合集

本仓库包含三个可分别安装的 Zeron 插件。每个插件目录都有自己的 `zeron-plugin.json` 和签名。安装器可以从 Git 仓库的指定子目录安装。

| 插件 | 目录 | 安装入口 |
| --- | --- | --- |
| CodeBuddy Credits | `plugin/` | [GitHub 子目录](https://github.com/HibernalGlow/zeron-codebuddy-credits/tree/main/plugin) |
| Heartbeat | `plugins/heartbeat/` | [GitHub 子目录](https://github.com/HibernalGlow/zeron-codebuddy-credits/tree/main/plugins/heartbeat) |
| Message Fork | `plugins/message-fork/` | [GitHub 子目录](https://github.com/HibernalGlow/zeron-codebuddy-credits/tree/main/plugins/message-fork) |

也可以用 Zeron CLI 安装，例如：

```sh
zeron tool call install_plugin '{"url":"https://github.com/HibernalGlow/zeron-codebuddy-credits/tree/main/plugins/heartbeat"}'
```

每个插件独立授权和更新。签名插件目录里的文件有改动时，需要由签名者重新签名，再分发更新。
