# 爱宠记 LovePet

以 Mac Studio 原生 iOS 主树为构建入口。Dot 的照护交接候选依赖 Studio 主树不存在的 HandoffView，旧补丁没有直接套用；对应候选源码放在 `reference/dot-handoff-candidate/`，不加入 App 构建。此次只提交源码和文本配置，不上传安装包、签名材料、运行数据、私人素材或二进制图标。完整资源请保留在原工作区。

带本地图标的 Studio 隔离副本通过 iOS Simulator 无签名构建；未复测无图标的远端快照或双机交接。可打开 `LovePet.xcodeproj` 查看工程。
