# 老卡阅读

基于 [SimpleUI](https://github.com/doctorhetfield-cmd/simpleui.koplugin) 和 [QiaomuUI](https://github.com/joeseesun/qiaomu-simpleui) 修改的 KOReader 插件。保留上游 GPL-3.0 许可证，非官方发布。

当前版本：**v3.0.0-qiaomu.35**

## 新增功能

- **Kindle 启动器改名换图标**：原生书架的 KOReader 启动项改为「老卡阅读」，配竖排黑白图标。
- **底栏 OPDS 入口**：原「资讯 / RSS」位置改为 OPDS，点击直接打开 KOReader 原生 OPDS 浏览器。乔木精选代码保留，但底栏不再显示「资讯」。
- **OPDS 书库自己配**：在「工具 → 老卡阅读 → OPDS 书库」填地址、端口、用户名和密码；配置好的书库排第一项，已有书库不受影响。
- **菜单品牌**：KOReader 工具菜单和关于页显示「老卡阅读」。
- **书籍封面保持原样**：进入 KOReader 后所有书仍用原来的封面；只有 Kindle 原生界面的启动器图标改了。

## 安装

下载 `simpleui.koplugin.zip`，解压得到 `simpleui.koplugin` 文件夹，放进 KOReader 插件目录替换原插件，重启 KOReader。Kindle 路径为 `koreader/plugins/`，Kobo 为 `.adds/koreader/plugins/`。

原版：[SimpleUI](https://github.com/doctorhetfield-cmd/simpleui.koplugin) · [QiaomuUI](https://github.com/joeseesun/qiaomu-simpleui) · [GPL-3.0](LICENSE)
