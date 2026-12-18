# Tappy macOS

独立的 macOS 菜单栏客户端：全系统按键与鼠标统计、本地 SQLite、可选同步到 Node.js 后端。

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

不需要 Apple Developer ID / 公证。构建使用稳定自签证书 `Tappy Code Signing`，这样普通用户授权一次「辅助功能」后，应用内更新一般不会丢权限。

```bash
chmod +x build.sh scripts/*.sh
./build.sh
open dist/Tappy.app
```

输出：

- `dist/Tappy.app`
- `dist/Tappy-x.y.z.dmg`（以及符号链接 `dist/Tappy.dmg`）

证书材料在 `~/.tappy-signing/`（首次构建自动生成）。**发版后不要重新生成**，否则用户的辅助功能授权会失效；换机器构建时把该目录拷过去即可。

安装：打开 DMG，将 Tappy 拖到 Applications。

### 普通用户首次打开

自签包会被 Gatekeeper 提示，按下面做一次即可：

1. **右键** Tappy → **打开** → 确认打开  
2. **系统设置 → 隐私与安全性 → 辅助功能** 开启 Tappy  
3. 之后应用内更新会覆盖安装并自动重启，一般无需再授权

## 权限

1. **系统设置 → 隐私与安全性 → 辅助功能** 开启 Tappy  
2. 若开关已开但仍无数据：删除旧条目后重新添加，并退出再打开应用  
3. 菜单栏 → **重新检测权限并开始统计**

## 统计内容

### 键盘

全系统按键次数与组合键（不记录按键顺序或输入文本）。

### 鼠标

本地按日累计，并随心跳上报：

| 字段 | 含义 |
|------|------|
| `clicks.left` / `right` / `middle` | 左键 / 右键 / 中键（滚轮按下） |
| `clicks.forward` / `back` | 侧键前进 / 后退（macOS 按钮号 4 / 3） |
| `clicks.other` | 其余额外按键 |
| `clicks.double` | 左键双击次数（一次双击计 1；两次按下仍计入 `left`，故不计入 `total`） |
| `scroll.up` / `down` | 滚轮方向（兼容触控板像素 delta） |
| `distancePx` | 光标移动像素距离（不存轨迹） |

菜单栏标题显示 `按键次数 · 鼠标点击`；菜单内可查看双击与滚轮次数。点击「设备」「设备 ID」可复制到剪贴板。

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

客户端约每 30 秒上报当日按键、组合键与鼠标快照（绝对累计值）。菜单栏 → **打开仪表盘** 会打开 `AppConfig.dashboardURL`。

## 开机自启

菜单栏 → **开机自启**（可勾选）。首次启动默认开启；关闭后不会再被自动打开。

## 应用内更新

当前版本：**1.1.6**。

启动后会检查 `GET /api/v1/releases/latest?platform=macos`。有新版本时，菜单第一行左侧为当前版本、右侧为红色「有新版本 x.y.z — 点击更新」（整行可点，菜单不关闭）。下载时显示进度条与百分比，菜单栏标题也会变为 `↓42%`；安装完成后等待进程退出再自动打开新版本。

发版包需用同一 `Tappy Code Signing` 证书签名（见上方构建说明），否则用户可能需重新授予辅助功能权限。

后端需配置 `RELEASE_MACOS_VERSION` / `RELEASE_MACOS_URL`（可选 `RELEASE_MACOS_NOTES`）。

## 隐私

只统计键码次数与鼠标聚合计数（点击按钮、滚轮方向、移动像素距离），不记录按键顺序、输入文本、点击坐标或移动轨迹。
