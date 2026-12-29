# TwinHarbor

在抹掉相机存储卡、归档工程或交付硬盘前，用两个文件夹核验备份。TwinHarbor 在 Mac 上按相对路径比对文件。大小相同的文件也会逐块计算 SHA-256，因此能发现只改动一个字节的副本。

**macOS 14+ (macOS 26+ 原生 Liquid Glass) · SwiftUI · 中文 / English · MIT**

[English guide](#english) · [构建与运行](#build) · [命令行](#cli)

![1.1 差异清单示例，两份 5 字节的路线表有不同的 SHA-256 摘要](Docs/comparison.png)

## 使用方法

1. 将原件文件夹拖到左侧、备份文件夹拖到右侧，或点选文件夹。也可以先点「试用示例」，用临时生成的文件体验核验流程。
2. 默认跳过隐藏项目。需要核验点文件、隐藏目录或设置了隐藏标记的文件时，勾选「包含隐藏项目」。
3. 按 ⌘R 开始核验。核验时保持两个目录不变。核验可取消，取消后不会显示部分结果。
4. 点「差异清单」可一键只看所有非一致项目（备份缺失、内容不同、备份多出、无法核验），或按单个状态筛选，并可叠加搜索相对路径。筛选后会显示当前可见数量，点「清除筛选」一键恢复全部结果。展开一行可查看摘要、问题说明，或在访达中定位文件。
5. 点「导出」可将当前可见结果导出为 CSV（筛选条中也提供「导出可见 CSV」快捷入口。当前无可见结果或正在筛选时会禁用导出，避免导出空表或过时结果），同时保留导出完整 JSON 或 CSV 报告到核验目录以外。报告含相对路径和文件摘要，分享前请检查文件名。CSV 会处理可能被表格软件解释为公式的文本，保留原始路径请用 JSON。

| 状态 | 含义 |
| --- | --- |
| 一致 | 相对路径、大小及 SHA-256 摘要相同 |
| 备份缺失 | 仅原件目录中存在 |
| 备份多出 | 仅备份目录中存在 |
| 内容不同 | 大小或摘要不同。大小不同时跳过哈希计算 |
| 无法核验 | 例如读取错误、读取中发生变化、类型冲突、符号链接或特殊文件。需要另外检查 |

## 核验范围

- 引擎只读，无需账号，没有遥测或上传。读取云盘占位文件可能触发系统下载。示例会在系统临时目录生成小文件。
- 不允许比较相同或嵌套的目录。选定的根目录会解析到实际路径。目录中的符号链接不作为文件读取。路径区分大小写，遵循 Swift 的 Unicode 规范等价规则。
- 仅比较普通文件的数据内容。空文件夹、权限、时间戳、扩展属性、资源分支和硬链接拓扑不在核验范围内。应用不复制、修复或删除文件。
- 核验不是原子快照。读取前后会检查文件身份和元数据，扫描结束前仍有可能发生改动。请对静止的目录运行，重要备份还应做恢复测试。结果与目录索引占用的内存随路径数量增长，文件内容按 1 MiB 分块读取。
- 界面在 macOS 26+ 上采用原生 SwiftUI Liquid Glass（顶栏、文件夹选择与交换、核验主动作、筛选与导出控件）并搭配浅海色背景，同时保留清晰的实色结果列表。遵循「减少透明度」「减弱动态效果」和深浅色外观，在 macOS 14/15 自动回退为原生实色样式。

<a id="build"></a>
## 构建与运行

构建需要带 macOS 26 或更新 SDK、Swift 6.2 或更新版本及 Swift Testing 的 Xcode 或 Command Line Tools。部署目标为 macOS 14。项目无第三方库。构建脚本会生成适用于当前 Mac 架构的应用和 ZIP，并对本地应用做临时签名，未做 Apple 公证。

```sh
git clone https://github.com/3281950-debug/TwinHarbor.git
cd TwinHarbor
bash Scripts/build.sh
open dist/TwinHarbor.app
```

<a id="cli"></a>
## 命令行

```sh
dist/TwinHarbor.app/Contents/MacOS/TwinHarbor verify --hidden "/Volumes/Card" "/Volumes/Archive/Card" > report.json
```

去掉 `--hidden` 可跳过隐藏项目。请将输出文件放在两个核验目录之外。脚本应检查退出码，尤其是 2 和 3。

| Exit | Meaning |
| --- | --- |
| 0 | At least one file checked and every entry identical |
| 1 | Missing, extra or changed files |
| 2 | Incomplete verification or error. Inspect issue rows or stderr |
| 3 | No entries in scope |

## English

TwinHarbor checks a local copy against its original folder. [Build the app](#build) with the macOS 26 SDK or later and Swift 6.2 or later. The deployment target is macOS 14. The build is ad hoc signed for local use and has no third-party dependencies. On macOS 26+, the top bar, folder pickers and swap control, verify action, active filter pill, and export controls use native SwiftUI Liquid Glass over a subtle shallow-sea backdrop while keeping the results list on a solid, high-contrast surface; macOS 14/15, Reduce Transparency, and Reduce Motion fall back cleanly. Try the built-in sample or drop two separate folders into the window. Press ⌘R to verify.

Click **Differences** to view every non-identical item (missing, changed, extra, and unverified) in one click, or pick an individual verdict, and stack relative-path search on top. When filtered, TwinHarbor shows the current visible count and provides a one-click **Clear filters** button. Expand any row to inspect digests, issue details, or reveal files in Finder. Use **Export** (or **Export visible CSV** in the filter bar) to save the currently visible rows as formula-safe CSV, or save the full report as JSON or CSV outside both input folders. Empty CSV exports and exports during active filtering or stale states are disabled automatically.

The verifier uses case-sensitive relative paths and streams matching-size files through CryptoKit SHA-256. Hidden items are excluded by default. The engine reads regular file contents only. It reports symbolic links inside the trees, special files and read failures as issues. A different size is enough to classify a file as changed. Empty folders, resource forks, extended attributes, metadata and hard-link relationships are outside its scope.

Keep both trees still. The comparison checks for mutations while hashing but cannot provide an atomic snapshot. Reading cloud files may cause macOS to download them. TwinHarbor sends no telemetry. Treat reports as private because they contain relative filenames and digests.

The [CLI](#cli) writes a versioned JSON report to stdout with an ISO 8601 completion time, hidden-item option, counts and entries. The two optional digest fields are absent when hashing was unnecessary or unsuccessful. Check the exit code even if a report was produced.

## Tests

```sh
swift test --disable-xctest
bash Scripts/build.sh
python3 Scripts/check.py --files 25000 --mib 1024
```

The Python 3 integration check uses disposable directories, compares each expected verdict, checks file contents and modification times before and after verification, and exercises a last-byte difference in two sparse files. Adjust the file count and MiB values for smaller runs.

[MIT License](LICENSE)
