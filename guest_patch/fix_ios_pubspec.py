#!/usr/bin/env python3
"""iOS CI 预构建修复：移除已失效的 Android 专用 git dependency_override。

上游 fork bggRGjQaUbCoE/screen_brightness 的 main 分支被删除（现默认分支 develop），
而 pubspec.yaml 仍以 `ref: main` 覆盖 screen_brightness_android，pub 会报
"Could not find a file named screen_brightness_android/pubspec.yaml"。
该包是 Android 平台实现，iOS 构建用不到；移除 override 并让 pub 重新解析
（需要时自动从 pub.dev 获取），比强行修 git ref 更可靠。
"""
import pathlib
import re

BLOCK = re.compile(
    r"^  screen_brightness_android:\n(?:(?:    .*|      .*|[ \t]*)\n)*",
    re.M,
)

for name in ("pubspec.yaml", "pubspec.lock"):
    p = pathlib.Path(name)
    t = p.read_text(encoding="utf-8")
    result, count = BLOCK.subn("", t, count=1)
    if count:
        p.write_text(result, encoding="utf-8")
    print(name, "removed block:", count)
