# 接入示例 / Source examples

下列 `.invalid` 域名供演示结构。请换成自己有权使用的服务。真实密码、请求头和带签名的链接请勿提交到仓库。

Replace the reserved `.invalid` hosts with services you are authorized to use. Keep credentials, private URLs and signed links out of shared configurations.

## 订阅 / Subscriptions

在「设置 → 配置源」导入本地 JSON 或 HTTP(S) 地址。单仓可包含 `sites`、`lives`、`parses`。多仓用 `urls`、`storeHouse` 或 `repositories`。子项使用网络地址，网络订阅中的相对路径按实际响应地址解析。最多访问 32 个不同的子地址，最多嵌套 4 层。局部错误会显示在「查看接入情况」。

Open **设置 → 配置源** for a JSON file or URL. The first example is a single subscription. The second combines remote subscriptions in the supplied order. Child references must resolve to HTTP(S).

```json
{
  "name": "个人片库",
  "sites": [
    {"key":"film","name":"电影","type":1,"api":"https://catalog.invalid/api","group":"家庭","searchable":1},
    {"key":"tv","name":"剧集","type":4,"api":"https://shows.invalid/feed","group":"家庭"},
    {"key":"private","name":"自建库","adapter":"alist","api":"https://files.invalid","root":"/Movies","version":"3","searchable":0}
  ],
  "lives": [
    {"name":"电视","url":"https://live.invalid/list.m3u","epg":"https://live.invalid/guide.xml.gz"}
  ],
  "parses": [
    {"name":"自建解析","url":"https://resolver.invalid/parse?url={url}","flags":["demo"]},
    {"name":"自建媒体转发","mode":"proxy","url":"https://gateway.invalid/media?src={url}"}
  ]
}
```

```json
{
  "name":"多个目录",
  "urls":[
    {"name":"家庭","url":"https://one.invalid/config.json"},
    {"name":"纪实","url":"https://two.invalid/config.json"}
  ]
}
```

「影视源 → 添加站点」可单独维护下列类型。搜索分组只对同一来源中的站点生效。关闭「允许搜索」可避免将搜索词发送到该站点。

| 接入方式 / Adapter | 配置与范围 / Scope |
| --- | --- |
| XML / JSON | `type: 0` 或 `1`，支持常见采集接口的列表、分类、详情和分集 / Common CMS feeds |
| AList | `adapter: "alist"`，使用服务根地址，可选根目录、Authorization 值和目录密码。支持 v2/v3 的目录、搜索和文件接口，权限由服务决定 / Authorized personal library |
| T4 | `type: 4` 或 `adapter: "t4"`，GET 首页、分类、搜索、详情，使用 `play`、`flag` 请求播放信息 / Remote HTTP service |
| CatOpen | `adapter: "catopen"`，向服务根地址的 `home`、`category`、`search`、`detail`、`play` 子路径 POST JSON |
| AppYs | `adapter: "appysv2"`，默认子路径 `index_video`、`video`、`search`、`video_detail`，可在 `ext` 覆盖 / Configurable endpoints |
| 网页规则 | `adapter: "rule"`，见下例 / Declarative HTML or JSON rules |
| 需要运行代码的扩展 | 仅通过[手动配对服务](devices.md)。需自备运行环境和兼容的本地插件 / [Optional companion](devices.md#english) |

## 规则和播放 / Rules and playback

在「添加站点」选择「声明式网页规则」，填入接口地址，将下例粘贴到规则框。也可选择本地规则文件，或使用 `{"ext":"https://catalog.invalid/rule.json"}`。兼容部分 DRPY、XBPQ 和 XYQ 静态字段，支持 CSS、分隔文本和 JSON 路径。不会执行任意脚本、表达式和 Android 代码。

Select **声明式网页规则** in the site editor. Supply a base URL and paste this rule or choose a local file. Only declarative fields are interpreted. The example expects list items with links and detail pages with a separate playlist container per stream.

```json
{
  "host":"https://catalog.invalid",
  "homeUrl":"/latest",
  "searchUrl":"/search?q={wd}&page={pg}",
  "url":"/category/{t}/{pg}",
  "class_name":"电影&剧集",
  "class_url":"1&2",
  "list":".all li",
  "name":"a&&Text",
  "link":"a&&href",
  "pic":"img&&src",
  "detailName":"h1&&Text",
  "detailContent":".summary&&Text",
  "tabs":"h2",
  "playList":".playlist",
  "playItem":"a",
  "playName":"Text",
  "playLink":"href"
}
```

播放接口可返回 `{"parse":0,"url":"https://media.invalid/a.mp4"}`，或在 `url` 中按名称、地址交替列出多档画质。`parse: 1` 或 `jx: 1` 可触发页面媒体识别或同仓解析。静态页面可识别公开的媒体标签和部分直链，不执行页面脚本。

普通解析接口应返回 JSON 或包含可识别媒体的网页。`mode: "proxy"` 表示接口直接提供媒体流，仅手选并确认后启用。`{url}` 替换为编码一次的完整播放地址。自定义转发服务应能自行处理分片。选择只对当前播放页的同站切集与预取有效。

Playback APIs can return a direct `url` or a list of alternating labels and URLs. Automatic resolution stays within the originating subscription and child collection. A `proxy` entry serves the stream itself and requires explicit selection. Confirm the destination before sending a potentially signed URL.

## 个人榜单 / Personal lists

在「首页 → 片库与榜单 → 配置榜单」指定本地文件或网络地址。支持 `subjects`、`items`、`list` 或多个 `channels`。带授权值的网络榜单须用 HTTPS 并直接返回内容。榜单只提供作品资料，播放源需另行查找。

Use **配置榜单** for a local JSON file or URL. Authenticated feeds require HTTPS without redirects. Lists supply metadata only. You choose when to look up playback sources.

```json
{"channels":[{"name":"本周推荐","subjects":[
  {"title":"潮汐来信","year":"2026","season":1,"episodes_count":36,"type":"tv","rating":{"value":9.2},"cover":"https://img.invalid/poster.png"}
]}]}
```

## 直播与节目单 / Live TV and schedules

「电视直播 → 管理直播列表」可粘贴 M3U 或分组 TXT，或选择文件和网址。分组文本可写 `纪实,#genre#`，下一行写 `海洋,https://live.invalid/channel.m3u8`。远程列表支持 JSON 请求头。节目单可用 XMLTV 或 JSON，也可指定 `https://guide.invalid/epg?id={id}&day={date}`。可替换 `{name}`、`{channel}`、`{id}` 和 `{date}`。

Import a file, URL or pasted playlist under **电视直播 → 管理直播列表**. Match `tvg-id` to your guide's channel ID. Catch-up needs a provider archive. The example uses start time in Unix seconds and duration in seconds.

```m3u
#EXTM3U x-tvg-url="https://guide.invalid/tv.xml.gz"
#EXTINF:-1 tvg-id="sea" tvg-logo="https://live.invalid/logo.png" group-title="纪实" catchup="default" catchup-days="3" catchup-source="https://live.invalid/archive?start={utc}&length={duration}",海洋
https://live.invalid/channel.m3u8
```

```json
{"channel":"sea","date":"2026-12-24","epg_data":[{"start":"12:00","end":"12:30","title":"海洋世界"}]}
```

## 字幕与弹幕 / Subtitles and timed comments

「设置 → 通用与播放」可预填文件地址或搜索模板，如 `https://text.invalid/find?q={title}&ep={number}&season={season}`。另支持 `{episode}` 和 `{year}`。点击「在线匹配」并确认请求后才发送相应字段。

Online matching accepts a file URL or a search template. The first example returns selectable files, the second provides timed comments. `time` uses seconds and `progress` uses milliseconds.

```json
{"list":[{"name":"简体中文","url":"./zh.srt"}]}
```

```json
{"comments":[{"time":2.5,"text":"灯塔亮了","mode":"top","color":"#ffdd99"}]}
```
