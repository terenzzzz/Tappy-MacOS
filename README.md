# Tappy macOS

独立的 macOS 菜单栏客户端：全系统按键计数、本地 SQLite、可选同步到 Node.js 后端。

同级独立仓库：`tappy-backend`、`tappy-web`。

## 要求

- macOS 13+
- Xcode Command Line Tools（`swiftc`）

## 地址配置

不在界面填写，改 `Sources/Tappy/AppConfig.swift`：

```swift
static let dashboardURL = "http://127.0.0.1:5173"  // Web 仪表盘
static let apiBaseURL   = "http://127.0.0.1:3847"  // 后端 API
```

## 构建与运行

```bash
chmod +x build.sh
./build.sh
open dist/Tappy.app
```

## 权限

1. **系统设置 → 隐私与安全性 → 辅助功能** 开启 Tappy  
2. 若开关已开但仍无数据：删除旧条目后重新添加，并退出再打开应用  
3. 菜单栏 → **重新检测权限并开始统计**

## 云同步

1. 启动 backend + web，在网页注册账号  
2. 复制注册时显示的 **API Key**  
3. 菜单栏 → **配置 API Key…**，粘贴并启用云同步  
4. 客户端约每 30 秒上报当日按键次数快照  

菜单栏 → **打开仪表盘** 会打开 `AppConfig.dashboardURL`（默认开发地址 `http://127.0.0.1:5173`）。

## 隐私

只统计键码次数，不记录按键顺序或输入文本。
