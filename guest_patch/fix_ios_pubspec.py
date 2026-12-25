#!/usr/bin/env python3
"""iOS CI 预构建修复：规避上游已失效的 git 依赖。

PiliPlus 2.0.9.2 发布后，上游作者删除/改动了若干 fork 仓库，导致按 pubspec.yaml
重新解析依赖时失败。这两处都与 iOS 构建无关，交由 pub.dev 官方包处理：
  1. screen_brightness_android —— Android 平台实现，main 分支已删除；移除 override。
  2. file_picker —— bggRGjQaUbCoE/flutter_file_picker 仓库已 404；改用同版本官方包。
脚本幂等，可在干净源码或已修复源码上重复运行。
"""
import pathlib
import re

INNER = r"(?:(?:    .*|      .*|[ \t]*)\n)*"
SB = re.compile(r"^  screen_brightness_android:\n" + INNER, re.M)
FP_LOCK = re.compile(r"^  file_picker:\n" + INNER, re.M)
FP_GIT = re.compile(
    r"^  file_picker:\n    git:\n"
    r"      url: https://github\.com/bggRGjQaUbCoE/flutter_file_picker\.git\n"
    r"      ref: dev\n",
    re.M,
)

# pubspec.yaml: 移除失效的 Android override；file_picker 换成 pub.dev 精确版本
p = pathlib.Path("pubspec.yaml")
t = p.read_text(encoding="utf-8")
t2, n1 = SB.subn("", t, count=1)
t3, n2 = FP_GIT.subn("  file_picker: 12.0.0-beta.6\n", t2, count=1)
if n1 or n2:
    p.write_text(t3, encoding="utf-8")
assert "screen_brightness_android" not in t3, "android override still present"
print("pubspec.yaml: removed override =", n1, ", file_picker switched =", n2)

# pubspec.lock: 删除这两个条目，让 pub 重新解析并写入 hosted 描述
p = pathlib.Path("pubspec.lock")
t = p.read_text(encoding="utf-8")
t2, n3 = SB.subn("", t, count=1)
t3, n4 = FP_LOCK.subn("", t2, count=1)
if n3 or n4:
    p.write_text(t3, encoding="utf-8")
print("pubspec.lock: removed android =", n3, ", file_picker =", n4)
