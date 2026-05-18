#!/usr/bin/env python3
"""
XMSkipAd 注入助手
在 Windows 上把 dylib 注入 ting.app，生成可重签的 IPA

用法：
  python inject_helper.py --ipa input.ipa --dylib XMSkipAd.dylib --output output.ipa

需要：
  - 先拿到编译好的 XMSkipAd.dylib（用 Mac 或 Linux 编译）
  - Windows 上用此脚本修改 IPA 结构
"""

import os
import sys
import zipfile
import shutil
import struct
import subprocess

def find_macho_in_app(app_path):
    """在 .app 目录找主二进制文件"""
    # 先找 Info.plist 里的可执行文件名
    plist = os.path.join(app_path, "Info.plist")
    executable = "ting"  # 默认值
    if os.path.exists(plist):
        # 简单解析（不依赖 biplist）
        with open(plist, 'rb') as f:
            data = f.read()
        if b'CFBundleExecutable' in data:
            import re
            m = re.search(b'CFBundleExecutable\s*</key>\s*<string>([^<]+)</string>', data)
            if m:
                executable = m.group(1).decode('utf-8')
                print(f"[*] 找到可执行文件: {executable}")
    
    exe_path = os.path.join(app_path, executable)
    if os.path.exists(exe_path):
        return exe_path
    # 默认
    return os.path.join(app_path, "ting")

def check_dylib_load_command(macho_path, dylib_path):
    """检查是否已经注入了 dylib"""
    with open(macho_path, 'rb') as f:
        data = f.read()
    name = os.path.basename(dylib_path).encode('utf-8')
    return data.find(name) != -1

def inject_dylib_with_insert_dylib(macho_path, dylib_name):
    """
    用 insert_dylib 工具注入
    注意：Windows 上无法直接运行 insert_dylib（需要 Mac/Linux）
    这里提供替代方案（修改 Mach-O load commands）
    """
    print(f"[*] 注入 {dylib_name} 到 {macho_path}")
    print("[!] Windows 上无法直接修改 Mach-O，请在 Mac/Linux 上执行：")
    print(f"    insert_dylib @executable_path/{dylib_name} {macho_path}")
    
    # 提供 Python 纯实现（修改 Mach-O load commands）
    # 这是一个简化版本，生产环境请用 insert_dylib
    return inject_dylib_python(macho_path, dylib_name)

def inject_dylib_python(macho_path, dylib_name):
    """
    纯 Python 实现 Mach-O dylib 注入
    在 LC_LOAD_DYLIB 后添加新的 load command
    注意：这是对 Mach-O 格式的简化操作，实际测试请用 insert_dylib
    """
    with open(macho_path, 'rb') as f:
        data = bytearray(f.read())
    
    # 检查是否已经注入
    if dylib_name.encode('utf-8') in data:
        print(f"[+] {dylib_name} 已经注入，跳过")
        return True
    
    print(f"[!] 纯 Python Mach-O 注入未完全实现")
    print(f"[!] 请使用 insert_dylib 工具（Mac/Linux）")
    print(f"[!] 或者把编译好的 dylib 放入 Frameworks/ 目录后用 TrollStore 注入功能")
    return False

def repackage_ipa(ipa_path, output_path, dylib_path):
    """
    重新打包 IPA：
    1. 解压 IPA
    2. 把 dylib 放入 ting.app/Frameworks/
    3. 修改二进制 load commands（需要 insert_dylib）
    4. 重新压缩成 IPA
    """
    work_dir = "._xmskipad_temp"
    if os.path.exists(work_dir):
        shutil.rmtree(work_dir)
    os.makedirs(work_dir)
    
    print(f"[*] 解压 IPA: {ipa_path}")
    with zipfile.ZipFile(ipa_path, 'r') as zip_ref:
        zip_ref.extractall(work_dir)
    
    app_path = os.path.join(work_dir, "Payload", "ting.app")
    if not os.path.exists(app_path):
        print("[!] 找不到 ting.app，检查 IPA 结构")
        return False
    
    # 创建 Frameworks 目录
    frameworks_dir = os.path.join(app_path, "Frameworks")
    os.makedirs(frameworks_dir, exist_ok=True)
    
    # 复制 dylib
    dylib_name = os.path.basename(dylib_path)
    dest_dylib = os.path.join(frameworks_dir, dylib_name)
    shutil.copy2(dylib_path, dest_dylib)
    print(f"[+] 已复制 {dylib_name} 到 Frameworks/")
    
    # 注入 load command
    macho = find_macho_in_app(app_path)
    print(f"[*] 主二进制: {macho}")
    inject_dylib_with_insert_dylib(macho, dylib_name)
    
    # 重新打包
    print(f"[*] 重新打包: {output_path}")
    cwd = os.getcwd()
    os.chdir(work_dir)
    try:
        with zipfile.ZipFile(output_path, 'w', zipfile.ZIP_DEFLATED) as zipf:
            for root, dirs, files in os.walk("."):
                for file in files:
                    file_path = os.path.join(root, file)
                    arcname = os.path.relpath(file_path, ".")
                    zipf.write(file_path, arcname)
        print(f"[+] 打包完成: {output_path}")
    except Exception as e:
        print(f"[!] 打包失败: {e}")
        return False
    finally:
        os.chdir(cwd)
        # 清理临时目录（可选）
        # shutil.rmtree(work_dir)
    
    return True

def main():
    if len(sys.argv) < 3:
        print("用法:")
        print("  python inject_helper.py --ipa input.ipa --dylib XMSkipAd.dylib --output output.ipa")
        print()
        print("注意：需要先有编译好的 XMSkipAd.dylib")
        print("编译方法：在 Mac 上执行：")
        print("  clang -dynamiclib -arch arm64 -framework UIKit -framework AVFoundation")
        print("    -framework Foundation XMSkipAd/Tweak.xm -o XMSkipAd.dylib")
        print("  (需要先安装 Theos 和 Logos)")
        return
    
    ipa_path = None
    dylib_path = None
    output_path = "output.ipa"
    
    i = 1
    while i < len(sys.argv):
        if sys.argv[i] == "--ipa" and i + 1 < len(sys.argv):
            ipa_path = sys.argv[i + 1]
            i += 2
        elif sys.argv[i] == "--dylib" and i + 1 < len(sys.argv):
            dylib_path = sys.argv[i + 1]
            i += 2
        elif sys.argv[i] == "--output" and i + 1 < len(sys.argv):
            output_path = sys.argv[i + 1]
            i += 2
        else:
            i += 1
    
    if not ipa_path or not dylib_path:
        print("[!] 缺少参数")
        return
    
    repackage_ipa(ipa_path, output_path, dylib_path)

if __name__ == "__main__":
    main()
