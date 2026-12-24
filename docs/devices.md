# 可选配套服务 · Optional companion

映潮本身不会启动插件或读取订阅指向的本地文件。需要扩展时，在自己控制的设备上手动运行配套工具。**插件拥有启动工具的系统账号权限。** 仅运行亲自核验的代码，推荐使用受限账号或虚拟机。工具限制请求、运行时间和输出大小，无法将任意插件隔离成安全代码。不要开放到公网。

## 在 Windows 上试用

1. 进入便携包的 `tools` 目录。根据需要安装 Node.js 18+、Python 3.9+ 或 JDK 17+。工具只依赖所选插件的运行环境。
2. 在本机新建 `media.txt`，写入一条有权播放的 HTTP(S) 视频地址。选下面一条命令运行。省略配置时示例使用不可播放的保留域名。
3. 在映潮的「设置 → 配置源 → 配对服务」输入终端显示的地址和一次性配对码。选择独立站点，或将服务绑定到一个已导入的脚本或规则站点。按需允许搜索和首页推荐。
4. 在「影视源」浏览，或在「设置 → 站点体检」按阶段检查。配对码五分钟内有效，用过即替换。会话最长十二小时，应用重启后需要重新配对。

```powershell
.\ReelTide-Bridge.exe --plugin .\samples\media.mjs --config .\media.txt --trust-local-code
.\ReelTide-Bridge.exe --plugin .\samples\media.py --config .\media.txt --trust-local-code
```

桌面 Java 示例只提供数据和示例地址。下列命令编译示例后启动服务。

```powershell
javac -d . .\samples\Sample.java
jar --create --file sample.jar Sample.class
.\ReelTide-Bridge.exe --plugin .\sample.jar --class Sample --trust-local-code
```

从源码运行时把命令中的可执行文件换为 `dart tool/bridge/server.dart`，示例路径以仓库根目录为准。可用 `--runtime` 指定解释器的完整路径，`--name` 自定义显示名。插件自行需要的依赖和授权由服务端提供，播放器不会转交订阅内容、插件路径、账号或存储目录。

## 连接与变更

- 默认仅监听 `127.0.0.1:7816`。可用 `--port` 更换端口。服务支持 HTTP POST 和 WebSocket，两者共用 `/v1`。
- 局域网请指定内网 IP，例如 `--listen 192.168.1.10 --cert chain.pem --key private.pem`。电脑须信任证书，地址要与证书匹配。使用 `https://` 或 `wss://` 连接。私钥留在服务设备。工具不自动发现设备，也不会打开防火墙端口。
- 服务终端输入 `p` 刷新配对码，输入 `q` 停止服务。插件主文件或配置修改后会暂停执行。检查改动，在终端输入 `r` 确认，再点播放器中的「重新加载」刷新缓存。外部依赖不在文件校验范围内，也应由服务端维护者检查。
- 点「断开」将立即停用本机授权、取消请求并尝试通知设备。离线时可直接停止设备上的服务。已下载文件、已复制地址和播放器已经打开的媒体不随配对撤销。
- 只允许执行服务端选择的文件。支持自包含的桌面 Java 类、导出方法的 JavaScript 模块及 Python 模块。依赖 Android 框架、专用脚本引擎或平台私有协议的插件需要在匹配环境中自行适配。

## 接口约定

每次请求单独启动一个插件进程。默认时限 12 秒，同时最多 3 个。JS/Python 可导出 `handle(method, params, config)`，Java 类可实现 `String handle(String method, String paramsJson, String config)`。配置为服务端选定文件的 UTF-8 文本。也可参考 `samples` 中的分方法实现。返回对象或 JSON 对象字符串，详情分集标识会原样传给播放方法。

请求头使用 `Authorization: Bearer <code-or-session>`。HTTP 请求体和 WebSocket 首条文本消息使用相同的 JSON 格式，一个连接对应一个请求。播放器拒绝重定向。请勿记录凭据。

```json
{"version":1,"method":"search","params":{"page":1,"keyword":"海风"}}
```

```json
{"version":1,"ok":true,"result":{"list":[{"vod_id":"1","vod_name":"海风"}]}}
```

| 方法 | 参数 | 返回的 result |
| --- | --- | --- |
| pair | 空对象，一次性配对码放在请求头 | session、id、name、engine、revision、actions |
| home | page、categories | class、list |
| category | page、id | list、pagecount |
| search | page、keyword | list、pagecount |
| detail | id | list 中包含 vod_play_from 和 vod_play_url |
| play | id、flag | url、parse，可选 header，使用 HTTP(S) 绝对地址 |
| reload / revoke | 空对象 | 当前 revision 或空对象 |

失败时返回 `{"version":1,"ok":false,"error":"unsupported"}`。业务方法仅收到表中所列参数，不接收配对密钥。

## English

Run this optional tool manually on a trusted machine. Plugins run with your account's privileges. Use a restricted account or VM. Only use reviewed local code and authorized media. The time and size limits do not provide a security sandbox.

From the portable package’s `tools` directory, run one of the examples above with Node 18+, Python 3.9+ or JDK 17+. For JS and Python, put one authorized HTTP(S) video URL in `media.txt`. In **设置 → 配置源 → 配对服务**, enter the displayed endpoint and one-use code. Choose a standalone site or associate a script entry. Search and home recommendations are opt-in. Codes expire after five minutes, sessions after twelve hours or when you close the app.

Use a trusted TLS certificate for LAN access. Keep keys private. Enter `p` for a new code, `r` to approve reviewed changes to the main file or configuration, or `q` to stop. Review dependencies separately. Use **断开** to revoke access. This companion uses the versioned protocol above and does not include Android or third-party script runtimes.
