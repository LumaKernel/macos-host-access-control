#!/usr/bin/env swift
// 指定したプロセスのウィンドウのうち、タイトルが一致するものの番号を出す（screencapture -l に渡す）。
// 使い方: scripts/window-id.swift <プロセス番号> <ウィンドウのタイトル>
import CoreGraphics
import Foundation

let args = CommandLine.arguments
guard args.count == 3, let pid = Int(args[1]) else {
    FileHandle.standardError.write("使い方: window-id.swift <プロセス番号> <タイトル>\n".data(using: .utf8)!)
    exit(2)
}
let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
let found = windows.first { w in
    (w[kCGWindowOwnerPID as String] as? Int) == pid && (w[kCGWindowName as String] as? String) == args[2]
}
guard let number = found?[kCGWindowNumber as String] as? Int else { exit(1) }
print(number)
