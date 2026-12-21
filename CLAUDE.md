# バージョニング

- 変更をコミットするごとに整数を +1。major/minor/patch の判断はしない
- 正本は `VERSION` のみ。semver 形式は `{n}.0.0`、タグは `v{n}.0.0`
- `Sources/HACCore/Version.swift` の `number` も同じ値に揃える（`VersionTests` と `scripts/build-app.sh` が一致を検査する）。`Info.plist` はビルド時に `VERSION` から書き込まれる
- main に push すると、`v{n}.0.0` のリリースが無ければ GitHub Actions（`.github/workflows/release.yml`）が作る
