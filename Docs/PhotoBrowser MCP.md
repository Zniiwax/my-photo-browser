# PhotoBrowser 本机 MCP

PhotoBrowser.app 自带本机 MCP 可执行文件 `Contents/MacOS/photobrowser-mcp`。它通过标准输入/输出运行，不启动 HTTP 服务，不需要打开 App，也不需要为识图配置 API 密钥。排版、整理和识图使用 App 自己的 Swift 核心；评分、旗标和标签使用同一份本地图库。默认不写图库、不移动原片；供预览和排版使用的导出文件只写到授权的成品目录。

## 在这台 Mac 接入 Codex

默认使用 PhotoBrowser 左侧「全部素材」里已加入的文件夹，包括已挂载的外接盘。不扫描全盘，也不会把历史索引当成授权。工作区变动会在下一次 MCP 调用时读取；拔掉的盘暂时跳过。如需限制到特定文件夹，可显式指定一个或多个 `--root`，它们会替代工作区范围，不会与工作区合并。

```bash
APP="$HOME/Documents/ChatGPT/my-ai-flow/PhotoBrowser/Dist/PhotoBrowser.app"
codex mcp add photo_browser -- "$APP/Contents/MacOS/photobrowser-mcp" \
  --exports "$HOME/Desktop/PhotoBrowser MCP 导出"
codex mcp list
```

如果之前已注册并指定 `--root`，把它和紧随其后的路径从已有配置中移除，保留 `--exports`。配置更新后开启新会话，避免沿用已启动的旧版本。

这套配置默认可以筛选星级、查图、分析照片、排版导出和预览整理；**不会**写评分或执行整理。需要写入时，可以在 Codex 的 MCP 设置里为同一条服务器命令追加 `--allow-writes`，并保留客户端的写操作确认。对于支持以下配置的 Codex 版本，也可以手工在现有配置里添加这一段（不要同时用上面的命令重复注册）：

```toml
[mcp_servers.photo_browser]
command = "/Users/wzx/Documents/ChatGPT/my-ai-flow/PhotoBrowser/Dist/PhotoBrowser.app/Contents/MacOS/photobrowser-mcp"
args = ["--exports", "/Users/wzx/Desktop/PhotoBrowser MCP 导出", "--allow-writes"]
default_tools_approval_mode = "writes"
```

客户端仍应把待变更的文件、评分或整理计划展示给你，得到同意后才传 `confirmed: true`。它只是调用参数，不是服务本身验证人类身份的机制。整理执行还要求本次预览的限时令牌；原文件或目标有变化时必须重新预览。默认整理是复制，移动需明确选择。

[Codex 官方 MCP 接入说明](https://developers.openai.com/codex/mcp/)。其他支持 stdio MCP 的客户端也可用相同的 command/args；必须能访问这台 Mac 及素材目录。Dot 不会因为项目中有这份文件就自动获得这个 MCP；若没有本地 stdio 接入能力，可在授权连接该 Mac 后从本机执行 MCP 请求。不要把本机图库暴露为公网服务。

## 能做什么

| 工具 | 用途 |
| --- | --- |
| `library_roots` | 查看当前授权范围及暂不可用的工作区根数量 |
| `media_find` / `media_metadata` | 按文件名、内容标签、星级、旗标和媒体类型筛选，按需查相机、镜头、尺寸和视频属性。不指定文件夹则查「全部素材」；搜索最多扫描 20,000 条。内容查询使用已分析的标签，不自动扫描上传，也不返回 GPS 坐标。 |
| `media_classify` / `catalog_index_content` | 用系统 Vision 分析指定照片。分析不写图库；索引入库需要写入模式和确认。 |
| `media_similar` | 查询指定文件夹内、已有视觉特征的相似照片。不是重复文件裁决。 |
| `catalog_set_rating` / `catalog_set_flag` | 打星或加旗标，写的是本地图书馆索引，不写原片。默认图库在 App 打开时也会刷新。 |
| `layout_list` / `layout_render` | 查询八种版式和相框模板；输出 PNG/JPG 并返回成品路径、文件 URI、实际尺寸。支持横竖混拼的黑白底和原图尺寸。 |
| `organize_preview` / `organize_apply` | 先展示逐项整理清单，再按确认执行；不覆盖同名文件，导出操作报告。 |

不提供已移除的 AI 编辑、Adopt、AirDrop 发送和删除原片。文件 URI 指向这台 Mac；远程客户端不一定能直接打开。原图不会通过 MCP 消息发送。

例子：“在指定目录里找四星以上的湖景照片，选六张横竖混拼，白底，输出 PNG，把成品路径给我。”内容查不到时先让工具分析已明确选定的一小组照片，不要擅自遍历全盘。
