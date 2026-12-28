# TrollVPN（Stage A：插件外壳与线路界面）

一枚 `TrollVPN.dylib`，用 TrollFools 注入任意目标 App 后提供：

- 首次启动的“导入魔戒配置”面板：粘贴订阅地址，插件直接用 `NSURLSession` 拉取、解析 Base64 / 节点链接 / Clash YAML 里的线路名，保存到当前 App 容器。兼容 Shadowrocket 专用 `vmess://...?...&remark=` 线路格式，并自动过滤“剩余流量 / 套餐到期 / 过滤掉 N 条线路”等提示项。
- 每次进程冷启动自动弹出线路列表面板，显示全部线路与数量，点选后记录线路并调用内核适配器。
- 右侧常驻两个可上下拖动的悬浮按钮：**选择线路**（重新打开线路面板）与 **关掉 VPN**（停止内核）。
- 透明穿透 `UIWindow` + 独立 App 容器持久化；App Store 更新后重新注入 dylib 即可。

**Stage A 的边界**：当前版本已完成界面、订阅拉取/解析、线路选择、悬浮窗与核心适配器接口；`TVVPNCore` 仍是占位实现，点选线路会提示“代理内核待接入”。下一阶段 Stage B 接入 `Libbox.xcframework`（sing-box）与 socket/URLSession 流量接管后，才会真正把所选线路用于目标 App 的网络流量。

## 文件结构

```text
TrollVPN/
├── Sources/
│   ├── TVSubscription.h / .m        # 订阅拉取、Base64/URI/YAML 线路解析、持久化
│   ├── TVVPNCore.h / .m             # 内核适配器接口（Stage B 替换为 Libbox 实现）
│   └── TVOverlay.h / .m             # 悬浮窗、导入面板、线路面板、按钮与交互
├── build.sh                         # macOS + Xcode + ldid 编译 TrollVPN.dylib
├── .github/workflows/build.yml      # GitHub Actions 自动出包
└── README.md
```

## Stage B 接入点（已预留）

`TVVPNCore` 只有两个入口：

```objc
- (BOOL)startWithLineName:(NSString *)lineName error:(NSError **)error;
- (void)stop;
```

Stage B 会在这个适配器里完成：

1. 线路名映射回订阅里的原始节点 URI，生成 sing-box outbound 配置；魔戒当前订阅使用 Shadowrocket 专用 VMess URI（`vmess://Base64(auto:uuid@host:port)?alterId=...&obfs=...&obfsParam=...&path=...&tfo=...&remark=...`），映射层会单独解析这套字段；
2. 启动内嵌 Libbox 的本地 `mixed` 入站（随机回环端口）；
3. 用 `NSURLSessionConfiguration` / `CFNetworkCopySystemProxySettings` 代理字典与 BSD `connect()`、UDP hook 接管宿主 App 流量；
4. 在 `stop` 里停掉 Libbox 服务、恢复原始代理设置与 socket 行为。

## 构建（Stage A）

1. 新建 GitHub 空仓库，把本目录全部文件推到仓库，保留 `.github/workflows/build.yml`。
2. Actions → **Build TrollVPN dylib** → Run workflow。
3. 下载 Artifact **TrollVPN-dylib**，得到 `TrollVPN.dylib`。
4. TrollFools → 选择目标 App → 注入 → 选 `TrollVPN.dylib` → 确认，重启目标 App。

本机 macOS：

```bash
brew install ldid-procursus
cd TrollVPN
chmod +x build.sh
OUT_DIR=dist bash build.sh
```

## 真机验收（Stage A）

| 操作 | 预期 |
|---|---|
| 首次打开目标 App | 弹出“首次使用 · 导入魔戒配置”面板 |
| 粘贴魔戒订阅地址并点“导入并解析” | 显示线路选择面板，线路数量与订阅一致 |
| 选择线路 | 内核适配器返回“代理内核待接入”，面板显示该提示；Stage B 接通后这里会启动代理 |
| 点“稍后连接” | 面板收起，保留右侧悬浮按钮 |
| 点悬浮“选择线路” | 重新弹出线路面板 |
| 点悬浮“关掉 VPN” | 调用内核适配器 stop；Stage B 接通后停止代理并直连 |
| 退出并重开目标 App | 首次导入面板转为线路选择面板 |
| 上下拖动悬浮条 | 悬浮条在屏幕右侧移动并限制在可视范围内 |

## 注意

- Stage A 只包含界面与订阅解析，选线后的流量代理在 Stage B 才生效。
- 订阅拉取使用宿主 App 的网络权限；http 订阅受目标 App 的 ATS 策略影响，建议用 https 地址。
- 订阅、线路与上次选线存在目标 App 的 `NSUserDefaults`；换一个注入目标时会各自独立保存。
- 当前交付为源码、构建脚本与 Actions 配置；本机步骤标为 NOT RUN，编译与真机回归在 Actions 与手机上完成。
