#!/usr/bin/env python3
"""iOS CI 预构建修复：规避上游已失效的 git 依赖（仅针对 2.0.9 时代的问题）。

2.0.9.2 发布后，上游作者删除/改动过若干 fork 仓库，导致 pub 重新解析依赖失败：
  1. screen_brightness_android —— Android 平台实现，main 分支已删除；移除 override。
  2. file_picker —— bggRGjQaUbCoE/flutter_file_picker 仓库已 404；改用 pub.dev 官方包。
2.1+ 上游已自行修复这些依赖，此时脚本直接跳过、不动 pubspec.lock。
脚本幂等，可在干净源码或已修复源码上重复运行。
"""
import pathlib
import re
import sys

INNER = r"(?:(?:    .*|      .*|[ \t]*)\n)*"
SB = re.compile(r"^  screen_brightness_android://n" + INNER, re.M)
FP_LOCK = re.compile(r"^  file_picker://n" + INNER, re.M)
FP_GIT = re.compile(
    r"^  file_picker://n    git://n"
    r"      url: https://github\.com/bggRGjQaUbCoE/flutter_file_picker\.git\n"
    r"      ref: dev\n",
    re.M,
)

p = pathlib.Path("pubspec.yaml")
t = p.read_text(encoding="utf-8")
needs_sb = bool(SB.search(t))
needs_fp = bool(FP_GIT.search(t))
if not (needs_sb or needs_fp):
    print("pubspec.yaml: no known broken override (2.1+ upstream), skip")
    sys.exit(0)

t2, n1 = SB.subn("", t, count=1)
t3, n2 = FP_GIT.subn("  file_picker: 12.0.0-beta.6\n", t2, count=1)
if n1 or n2:
    p.write_text(t3, encoding="utf-8")
assert "screen_brightness_android" not in t3, "android override still present"
print("pubspec.yaml: removed override =", n1, ", file_picker switched =", n2)

p = pathlib.Path("pubspec.lock")
t = p.read_text(encoding="utf-8")
t2, n3 = SB.subn("", t, count=1)
t3, n4 = FP_LOCK.subn("", t2, count=1)
if n3 or n4:
    p.write_text(t3, encoding="utf-8")
print("pubspec.lock: removed android =", n3, ", file_picker =", n4)
