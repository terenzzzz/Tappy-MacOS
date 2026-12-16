# Tappy macOS

独立的 macOS 菜单栏客户端：全系统按键计数、本地 SQLite、可选同步到 Node.js 后端。

同级独立仓库：`tappy-backend`、`tappy-web`。

## 要求

- macOS 13+
- Xcode Command Line Tools（`swiftc`）

## 地址配置

复制 `.env.example` 为 `.env`（已 gitignore），按需修改：

```bash
cp .env.example .env
```

```env
TAPPY_DASHBOARD_URL=http://127.0.0.1:5173
TAPPY_API_BASE_URL=http://127.0.0.1:3847
```

线上可将两者都设为同一域名（例如 `https://tappy.terenzzzz.cn`）。

`./build.sh` 会把 `.env` 打进 app；未配置时回退到上述本地默认地址。也可在 `~/Library/Application Support/Tappy/.env` 覆盖已安装版本。

## 构建与运行

```bash
chmod +x build.sh
./build.sh
open dist/Tappy.app
```

安装包输出：

- `dist/Tappy.app`
- `dist/Tappy-1.0.0.dmg`（以及符号链接 `dist/Tappy.dmg`）

安装：打开 DMG，将 Tappy 拖到 Applications。

## 权限

1. **系统设置 → 隐私与安全性 → 辅助功能** 开启 Tappy  
2. 若开关已开但仍无数据：删除旧条目后重新添加，并退出再打开应用  
3. 菜单栏 → **重新检测权限并开始统计**

## 云同步

支持两种配置方式（并存，以后一次保存为准）：

### 方式一：通过网页登录（推荐）

1. 菜单栏 → **云同步设置…** → **通过网页登录**  
2. 系统浏览器打开授权页（`/connect`）；登录并点「授权」  
3. 客户端经本机回环回调 + PKCE 自动换取并保存 API Key，显示「已登录：用户名」  
4. 可点「退出登录」清除已保存的 Key  

### 方式二：手动粘贴 API Key

1. 在网页注册账号并复制 **API Key**  
2. 菜单栏 → **云同步设置…**，在「或手动填写 API Key」处粘贴并启用云同步  

客户端约每 30 秒上报当日按键次数快照。菜单栏 → **打开仪表盘** 会打开 `AppConfig.dashboardURL`。

PKCE 自检（可选）：

```bash
swiftc -framework CryptoKit -framework Security -o /tmp/verify-pkce scripts/verify-client-auth-pkce.swift
/tmp/verify-pkce
```

## 隐私

只统计键码次数，不记录按键顺序或输入文本。
