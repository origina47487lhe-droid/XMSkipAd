# XMSkipAd - 喜马拉雅广告加速 Tweak 编译 & 使用指南

## 文件说明

```
XMSkipAd/
├── XMSkipAd.m           ← 纯 Obj-C 源码（无 Logos 依赖，可直接 clang 编译）
├── Tweak.xm            ← Logos 版本（需要 Theos，功能相同）
├── Makefile            ← Theos 编译配置
├── control             ← Debian 包信息
├── inject_helper.py    ← IPA 注入辅助脚本
└── .github/workflows/
    └── build.yml       ← GitHub Actions 自动编译（推荐）
```

---

## ✅ 方案一：GitHub Actions 自动编译（强烈推荐）

**不需要任何本地环境，5 分钟出 dylib**

### 步骤：

1. **在 GitHub 上新建一个仓库**，比如叫 `XMSkipAd`
2. **把整个 `XMSkipAd/` 文件夹上传到仓库**
3. **打开 GitHub Actions 标签页**，会看到自动开始编译
4. **编译完成后**，在 Artifacts 里下载 `XMSkipAd-dylib.zip`
5. **解压得到 `XMSkipAd.dylib`**

### 使用方法：

```
在 iPhone 上用 TrollStore：
1. 打开 TrollStore
2. 点击 "+" → "Import Tweak"
3. 选择 XMSkipAd.dylib
4. 选择 ting.app（喜马拉雅）
5. 点击 "Inject" 注入
6. 重启喜马拉雅
7. 屏幕右上角出现 🎵 悬浮按钮，点击弹出菜单
```

---

## ✅ 方案二：本地编译（需要 Mac 或黑苹果）

### Mac 上编译：

```bash
# 安装 Theos
git clone --recursive https://github.com/theos/theos.git ~/.theos
export THEOS=~/.theos

# 进入目录
cd ~/Desktop/XMSkipAd

# 编译 Tweak（生成 .dylib + .deb）
make package FINALPACKAGE=1

# 或者直接编译纯 .m 文件（不需要 Theos）
cd ~/Desktop/XMSkipAd
clang -dynamiclib \
  -arch arm64 \
  -isysroot /Applications/Xcode.app/Contents/Developer/Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS.sdk \
  -framework UIKit \
  -framework AVFoundation \
  -framework Foundation \
  XMSkipAd.m \
  -o XMSkipAd.dylib \
  -std=c99 -w
```

---

## ✅ 方案三：纯 Obj-C 编译（Windows WSL2，需要 iOS SDK）

### 在 Windows PowerShell 里：

```powershell
# 1. 下载 iOS SDK（从 theos/sdks 仓库）
wsl -d Ubuntu -e bash -c "
cd ~
git clone https://github.com/theos/sdks.git
ls sdks/iPhoneOS16.5.sdk/
"

# 2. 在 WSL 里安装 clang
wsl -d Ubuntu -e bash -c "sudo apt update && sudo apt install -y clang"

# 3. 编译（如果 clang 支持 --target=arm64-apple-ios）
wsl -d Ubuntu -e bash -c "
cd /mnt/d/Users/Administrator/Desktop/XMSkipAd
clang -dynamiclib \
  --target=arm64-apple-ios12.0 \
  -isysroot ~/sdks/iPhoneOS16.5.sdk \
  -I ~/sdks/iPhoneOS16.5.sdk/usr/include \
  XMSkipAd.m \
  -o XMSkipAd.dylib \
  -std=c99 -w
ls -la XMSkipAd.dylib
"
```

**注意：** WSL 里的 clang 默认不支持 `arm64-apple-ios` target，需要安装 `llvm` 交叉编译版本。

---

## 🔧 方案四：Windows 本地编译（最简单，不用 Mac）

### 用在线编译服务：

1. 访问 https://gitpod.io/
2. 新建工作区，选择 GitHub 仓库
3. 在 Gitpod 终端里：
   ```bash
   brew install theos
   cd /workspace/XMSkipAd
   make package
   ```
4. 下载编译好的 `XMSkipAd.dylib`

---

## 📱 注入到 iPhone（巨魔 TrollStore）

拿到 `XMSkipAd.dylib` 后：

### 方法 A：TrollStore 直接注入

1. 把 `XMSkipAd.dylib` 传到 iPhone（AirDrop/文件 App）
2. 打开 **TrollStore**
3. 点 **"+"** → **"Import Tweak"**
4. 选择 `XMSkipAd.dylib`
5. 选择 **`ting.app`**（喜马拉雅）
6. 点 **"Inject"**
7. 回到桌面，打开喜马拉雅

### 方法 B：修改 IPA 后重签

```bash
# 需要有 macOS 或 Linux 环境
# 1. 解压 IPA
unzip ting.ipa -d Payload/

# 2. 把 dylib 放入 Frameworks/
cp XMSkipAd.dylib Payload/ting.app/Frameworks/

# 3. 用 insert_dylib 修改二进制
insert_dylib @executable_path/Frameworks/XMSkipAd.dylib Payload/ting.app/ting

# 4. 重新打包
zip -r ting_modified.ipa Payload/

# 5. 用 AltStore/Sideloadly 安装
```

---

## 🎮 使用说明

1. **打开喜马拉雅**，触发广告
2. **屏幕右上角会出现 🎵 悬浮按钮**
3. **点击悬浮按钮**，弹出菜单：
   - 🚀 **自动模式**：一键开启所有功能
   - ⚡ **加速播放**：16x 加速广告视频
   - 👆 **自动点击**：自动点击落地页按钮
   - ⏭ **强制跳过**：强制显示跳过按钮
   - 🎁 **一键领取**：强制触发奖励领取
   - ❌ **关闭菜单**
4. **拖拽悬浮按钮**可以移动位置
5. 建议开启 **自动模式**，会自动处理所有步骤

---

## ⚠️ 注意事项

1. **先测试一个小号**，确认不会被风控
2. **不要短时间内频繁操作**，适当间隔
3. **服务端可能检测异常**，建议适度使用
4. 如果悬浮按钮不显示，查看 **控制台日志**：
   ```
   frida -U com.gemd.iting -e "console.log('hooked')" 
   ```

---

## 🐛 调试

如果 Tweak 没有生效：

1. 查看设备日志（`Window → Devices and Simulators → Open Console`）
2. 过滤 `[XMSkipAd]` 关键字
3. 确认 dylib 已正确注入（`otool -L ting.app/ting`）
4. 尝试重启设备

---

## 📞 需要帮助？

把编译报错 / 运行日志发给我，我帮你分析。
