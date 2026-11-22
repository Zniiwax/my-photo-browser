# 相机文件整理（camera-organizer）

把相机 / 手机导出的文件夹，自动整理成「照片和视频分开 + 按拍摄日期归档」的结构。
独立小工具，不依赖 AI 策展项目，不联网、不改动照片内容、不重命名文件。

```
归档/
  照片/
    2023-01-01/  IMG_0001.HEIC  IMG_0001.AAE
    2023-05-04/  PXL_20230504_101112.jpg
    2023-09-15/            ← 这一天混着多种类型，才多一层
      HIF/    DSC_20230915_101500.HIF
      RAW/    DSC_20230915_101600.ARW
      iPhone/ IMG_20230915_101112.HEIC
  视频/
    2023-01-01/  GX010001.MP4
    2023-05-04/  IMG_0001.MOV
```

**照片再按来源分一层**：混在一起导出时，一眼能看出哪张是相机 RAW、哪张是索尼的 HIF、
哪张是 iPhone 拍的。关键是**只有当某一天混着不止一种类型时才会多这一层目录** ——
一天里只有一种类型时（比如这天全是 iPhone 照片），目录结构跟以前完全一样，不添多余的层级。

视频不细分，iPhone 的 MOV 和相机的 MP4 放在同一个 `视频/` 下。

## 最快用法（不用命令行）

先想试手感：双击 **`试试示例.command`**，它会拿 `示例/导出` 里的假文件演示一遍（复制模式，不会碰真实照片）。

整理真实文件：

1. 双击 **`整理相机文件.command`**（也可以把导出的文件夹直接拖到它的图标上）。
2. 按提示填：来源文件夹 → 归档文件夹 → 移动还是复制。
3. 它会先跑一次**预览**（列出每个文件会去哪里），你确认后才真的动手。

移动模式下每次都会写一份日志，弄错了可以双击 **`撤销上次整理.command`** 把文件搬回去。

> 首次双击如果被 macOS 拦住：右键 → 打开 → 打开。如果提示没有执行权限，在终端里执行一次
> `chmod +x "整理相机文件.command" "撤销上次整理.command"`。

## 命令行用法

```bash
python3 organize.py ~/Downloads/导出 -d ~/Pictures/归档            # 预览 + 确认后移动
python3 organize.py ~/Downloads/导出 -d ~/Pictures/归档 --dry-run  # 只看会怎么整理
python3 organize.py ~/Downloads/导出 -d ~/Pictures/归档 --copy -y  # 复制一份，原文件保留
python3 organize.py --undo ~/Pictures/归档/.整理日志/organize-20260101-120000.json
python3 organize.py --self-test                                   # 自检，不动你的文件
```

常用参数：

| 参数 | 作用 |
| --- | --- |
| `--copy` | 复制而不是移动（默认移动） |
| `-n, --dry-run` | 只预览，不改任何文件 |
| `--layout day\|month\|year\|flat` | 日期层级，默认 `day`（`2023-05-04`） |
| `--no-split` | 照片和视频不分开，只按日期分 |
| `--no-split-photos` | 照片不再细分 HIF / RAW / iPhone（默认会细分） |
| `--hif-dir` / `--raw-dir` / `--iphone-dir` / `--other-photo-dir` | 这几个子目录的名字，默认 `HIF` / `RAW` / `iPhone` / `普通照片` |
| `--keep-live-pairs` | 实况照片的 `.MOV` 跟同名照片放同一个文件夹 |
| `--others` | 非照片 / 视频也归档到 `其他/`（默认留在原地） |
| `--on-conflict rename\|skip\|overwrite` | 目标同名时怎么办，默认 `rename`（加 `_1`，绝不覆盖） |
| `--prune-empty-dirs` | 移动后清掉来源里的空文件夹 |
| `-y, --yes` | 不询问直接执行（脚本里用） |

## 日期是怎么定的

按可靠性从高到低，拿到就停：

1. **照片 EXIF** 拍摄时间（`DateTimeOriginal` → `DateTimeDigitized` → `DateTime`）
   —— 相机 RAW（ARW / CR2 / NEF…）Pillow 打不开，但它们的 EXIF 就在 TIFF 的 IFD 里，
   工具**自己直接读**（不解码传感器数据，很快，也不依赖 Pillow）。
2. **视频元数据**：MOV/MP4 容器的创建时间（UTC 自动换算成本机时区，跨零点不会错一天）
3. **文件名**里的日期：`IMG_20230101_123456`、`PXL_20230101_123456789`、`2023-01-01`、`2023.01.01`
4. **文件时间**（修改时间与创建时间取较早者）

> 第 1 步里的「自己读 RAW 的 EXIF」很重要：不然 RAW 会按「**拷贝到电脑的那天**」归档，
> 同一张照片的 RAW 和 HIF 还会被拆到两天去。

预览里会写明每个文件用的是哪种来源；用「文件时间」的数量会单独提醒，方便你抽查。

## 类型判定

- **照片**：jpg / jpeg / png / heic / heif / webp / tif / gif + RAW（dng、cr2、cr3、nef、arw、raf、rw2、orf…）+ HIF
- **视频**：mov / mp4 / m4v / avi / mkv / mts / m2ts / 3gp / webm / mxf + 运动与全景（insv、lrv、braw）
- **附属文件**：`.AAE`（iPhone 编辑记录）、`.XMP`、`.THM`（缩略图）、`.SRT` —— 跟随同名照片 / 视频一起走，不会被当成独立文件
- **其他**：`.txt`、工程文件等，默认留在原地，加 `--others` 才归档

### 照片是怎么细分类型的

按这个顺序判断，拿到就停：

1. **`.hif`** → HIF（索尼的压缩 RAW）
2. **RAW 扩展名**（arw / cr2 / cr3 / nef / dng / raf…）→ RAW
3. **EXIF 里的相机厂商是 Apple** → iPhone（要装了 Pillow 才读得到）
4. **文件名像 iPhone**（`IMG_0001` / `IMG_E0001` / `IMG_20230915_101112`）→ iPhone
5. 都不是 → **普通照片**（相机直出的 JPG 之类，不会被误判成 iPhone）

> 换了目录名就用 `--hif-dir` / `--raw-dir` / `--iphone-dir` / `--other-photo-dir` 改。

要加自己的扩展名：`--photo-ext png,webp` / `--video-ext insv,lrv`，
或直接改 `camera_organizer/media_types.py` 顶部的清单。

## 安全性

- 默认**移动**，但先预览再确认；不放心就用 `--copy`。
- **绝不覆盖**：目标已有同名文件时自动加 `_1`、`_2`。
- **不会重复搬**：目标已有同名同大小文件时视为已归档，直接跳过（可重复运行）。
- **可撤销**：移动模式写 JSON 日志到 `<归档>/.整理日志/`，`--undo` 按日志搬回；复制模式不删归档，需要手动清理。
- 空文件（可能还在写入）会跳过；非照片视频不动；符号链接不跟随；隐藏文件（`.DS_Store` 等）忽略。
- 原文件内容不会被修改：只搬位置，不改名、不转码、不写 EXIF。

## 环境

- macOS / Linux，Python 3.9+。**不装任何依赖也能跑**：
  相机 RAW 的 EXIF 是自己读 TIFF 头解析的，没有 Pillow 也拿得到拍摄时间；
  只有 HEIC / JPEG 这类要解码的格式才需要 Pillow（日期会退回到文件名 / 文件时间）。
- 想要读全部格式的 EXIF 和 HEIC：`pip install pillow pillow-heif`。
  `.command` 会自动挑选装了 Pillow 的解释器（顺序：`./.venv` → `../.venv` → Anaconda → `python3` → Homebrew → 系统 Python），
  并在标题下告诉你「照片 EXIF 拍摄时间：可读 ✅ / 读不到 ⚠️」。
- 跑测试：`python3 -m pytest`（需要 pytest）。
