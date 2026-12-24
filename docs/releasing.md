# Windows 构建与发布 / Windows releases

[Windows CI](https://github.com/ansaryelser/ReelTide/actions/workflows/windows.yml) · [工作流源码 / Workflow](../.github/workflows/windows.yml) · [更新记录 / Changelog](../CHANGELOG.md)

| 触发方式 / Event | 结果 / Result |
| --- | --- |
| 指向 `main` 的 PR、推送到 `main`、手动运行 / PR to main, push to main or manual run | 执行检查并上传 Windows x64 构建产物，保留 14 天 / Test and upload Windows artifacts for 14 days |
| 推送正式标签 `vX.Y.Z` / Push a stable version tag | 版本与提交检查通过后构建，校验成功再发布 GitHub Release / Check the version and commit, build, verify and publish a GitHub Release |

### 维护者操作

1. 在准备发布的 PR 中将 `pubspec.yaml` 更新为 `X.Y.Z+构建号`，递增构建号，更新 [CHANGELOG.md](../CHANGELOG.md)。应用从 Windows 构建信息读取版本。
2. 合并后确认目标提交的 Windows CI 成功。在该提交上运行[原生播放检查](development.md)。通过 `.\tool\check-portable.ps1` 验证缺件、首次启动、重启及模拟升级。
3. 确认本地工作区干净，`origin` 指向目标仓库，然后在 PowerShell 中执行以下命令。**最后一条命令会触发公开发布。**

```powershell
git switch main
git pull --ff-only origin main
git fetch origin --tags
$version = .\tool\check-version.ps1
$tag = "v$version"
git log -1 --oneline
git tag -a $tag -m "ReelTide $tag"
git push origin "refs/tags/$tag"
```

若任何步骤报错，请停下检查，尤其不要移动或重新推送已经发布的标签。工作流拒绝版本不匹配、未进入 `main` 的提交和已有同名 Release。手动运行只会生成构建产物。

### Maintainer steps

1. Bump the version and build number in `pubspec.yaml` using `X.Y.Z+BUILD`, and update [CHANGELOG.md](../CHANGELOG.md) in the release PR. The displayed version comes from Windows build metadata.
2. After merging, confirm Windows CI passed for the intended commit. Run the [native player check](development.md), then use `.\tool\check-portable.ps1` to check missing files, first launch, restart and upgrade with a test profile.
3. Confirm a clean tree and the correct `origin`, then run the PowerShell commands above. **The final push triggers public release.** Stop if a command fails. Never move a published tag.

Tags must match the version without its build suffix and point to a commit in `main`. The workflow does not overwrite an existing release. Manual runs only create build artifacts.

### 验收与故障处理 / Verification and recovery

- 标签任务还会从固定地址下载并核验播放库对应源码，连同校验值单独发布。升级播放库时，同步更新 [CMake](../windows/player_runtime.cmake) 中的归档与哈希、[校验程序](../tool/check_runtime.dart) 中的 DLL 和许可目录摘要、[组件说明](third-party.md)及发布任务中的源码版本和 SHA-256。
- The tag job verifies and publishes the corresponding library source as a separate asset. When changing SDKs, update CMake, the binary and license checks, component notices and the release job's pinned source URL and SHA-256 together.
- 发布后从 [Releases](https://github.com/ansaryelser/ReelTide/releases) 下载便携包、对应源码和各自的校验文件。运行播放器只需 ZIP。 / For release verification, download the ZIP, corresponding source and both checksums. Only the ZIP is needed to run the app.

```powershell
foreach ($file in 'ReelTide-Windows-x64.zip','libmpv-windows-20261113-2-sources.tar.xz') {
    $expected = (Get-Content "$file.sha256" -Raw).Trim().Split(' ')[0]
    if ((Get-FileHash $file -Algorithm SHA256).Hash -ne $expected) { throw "Checksum mismatch for $file" }
}
```

- 网络或运行器故障可以在 Actions 页面重跑失败的任务。若已生成草稿，先核对内容和资产，避免覆盖。发布后需要修复时，递增版本并重新发布。
- For transient failures, rerun the failed jobs in Actions. Inspect any existing draft and assets first. Ship fixes to a published build under a new version.
- PR 与构建任务只读。仅标签发布任务使用 GitHub 自动提供的 `GITHUB_TOKEN` 写入 Release，无需上传个人令牌或 SSH 私钥。
- PRs and builds use read-only permissions. Only the tag release job has write access through GitHub's built-in token. No personal tokens or SSH keys are needed.
