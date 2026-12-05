<p align="right">
  <strong>简体中文</strong> · <a href="README.md">English</a>
</p>

# 资源目录（Assets）

本目录集中存放可复用的资源（字库、图片、音乐等），按资源类型分子目录管理。每个资源放在其类型对应的子目录，并记录放置路径、命名方式、集成方式与来源/许可。二进制资源（字体、图片、音频）不属于纯 markdown 文档，请勿与文档混放。涉及版权/授权的资源需注明来源与许可。

## 字库（fonts）

可复用的字库文件与生成的字库源码放在 `fonts/`。

- 命名要能反映字族、字重、字级与格式。
- 记录来源、许可、字符范围、转换命令与目标放置路径。
- 添加字库前评估 Flash 与内部 RAM 影响；ESP32-C3 无 PSRAM。
- 不提交许可不允许分发的字库。

Vice Grid 的固定简体中文界面使用 `fonts/` 下的 14、20 像素 4 位字库子集。来源为 [Noto Sans CJK SC Regular，Sans2.004](https://github.com/notofonts/noto-cjk/blob/Sans2.004/Sans/OTF/SimplifiedChinese/NotoSansCJKsc-Regular.otf)，采用 [SIL OFL 1.1](fonts/OFL-NotoSansCJK.txt)，仓库不附带原始 OTF。各生成文件记录了完整转换参数，按参数与对应的 `.symbols.txt` 字符清单使用 `npx --package lv_font_conv@1.5.3 lv_font_conv` 重建。GTA 组件仅在 Vice Grid 固件中编入这些子集。固定清单不支持任意道路名、地点名。

Vice Grid 的独立[地点字库](fonts/vice_grid_place_zh_14.c)使用相同的来源和许可，规格为 14 像素、2 位灰度。覆盖 GB2312 一级和二级汉字 6,763 个、可打印 ASCII，以及省略号、间隔号、全角括号。[生成脚本](fonts/generate_vice_grid_place_zh_14.py)包含精确的字符范围、源文件哈希和转换器版本。运行 `python3 assets/fonts/generate_vice_grid_place_zh_14.py /path/to/NotoSansCJKsc-Regular.otf` 可重新生成。此字库只用于地点名称，不作为全局默认字库；对于字库之外的文本需提供明确的显示降级方式，不视为支持所有汉字或 Unicode。

## 图片（images）

可复用的源图与生成的显示资产放在 `images/`。

| 文件 | 尺寸与格式 | 用途与来源 |
| --- | --- | --- |
| [`images/home.jpg`](images/home.jpg) | 3840 × 2160，JPEG | 嵌入中英文项目 README 的产品主图，突出 AI Passport 产品形象与开放、人人可创作的理念。 |
| [`images/readme-hardware-specs.png`](images/readme-hardware-specs.png) | 2172 × 724，PNG RGBA | 保留为可选技术参考图，不再用于首页主视觉。于 2026-09-17 使用内置图像生成工具为本仓库生成；已根据文档中的硬件能力契约核对图中的六项标签与参数。 |
| [`images/logo-wordmark.png`](images/logo-wordmark.png) | 1648 × 336，PNG RGBA | 从仓库原始 `images/logo.png` 中精确裁切并去除背景的黑色字标；用于中英文项目 README 的浅色主题。 |
| [`images/logo-wordmark-dark.png`](images/logo-wordmark-dark.png) | 1648 × 336，PNG RGBA | 提取字标的白色版本；README 使用 `<picture>` 在 GitHub 深色主题下显示。 |

- 使用描述性命名，并记录尺寸、像素格式、转换步骤与目标路径。
- 优先采用适合 240 × 320 RGB565 显示的格式，并纳入 Flash 与内部 RAM 考量。
- 许可允许时保留可编辑源文件，并记录来源与许可。
- 图片中不得包含设备二维码秘密、凭证或个人数据。

## 音乐与音效（music）

可复用的音乐与音效源码放在 `music/`。

- 记录来源、许可、采样率、位深、声道、转换命令与目标路径。
- 与当前 BSP 音频路径匹配时优先采用 16 kHz、16 位单声道 PCM。
- 嵌入音频前评估 Flash 与内部 RAM 成本；长录音应流式或分块。
- 无再分发许可不提交媒体文件。

## Vice Grid 海岸夜景主题

手机资源目录包括原创海岸插画和不含透明通道的 1024 像素图标。插画只出现在待机页，不作为路线或地形数据，导航地图不复用游戏截图或素材。灵感来自美术总监 Aaron Garbut 在[原版画面访谈](https://www.gamespot.com/articles/grand-theft-auto-vice-city-graphics-qanda/1100-2881042/)提到的粉调建筑、夕阳和有色霓虹，以及 [Rockstar 原版游戏资料](https://www.rockstargames.com/games/vicecity)。手机、锁屏和 Passport 同用深海蓝和暖奶油白，薄荷色提示转向，亮粉集中给主路线。行驶界面不画虚构道路。
