# 推送前验证记录

验证时间：2026-12-03
验证环境：D:\\线上比赛项目\\moontiles_verify（git archive 导出的 HEAD 干净副本）

## 为什么用导出副本

原工作目录里有一个无法删除的残留目录 tmpabbo9z5r（tempfile 崩溃遗留，ACL 拒绝访问），
导致 moon 遍历包时失败（os error 5），moon fmt --check 与 moon check 都返回 RC=-1。
用 git archive 导出已提交内容后，该残留不被带出，全部门禁可正常执行。

## 验证结果

| # | 命令 | 退出码 | 结果 |
| --- | --- | --- | --- |
| 1 | moon fmt | 0 | 通过 |
| 2 | moon fmt --check | 0 | 通过 |
| 3 | moon check --target wasm-gc --deny-warn | 0 | 通过 |
| 4 | moon build --target wasm-gc | 0 | 通过，产物 moontiles.wasm |
| 5 | moon test --target wasm-gc | 0 | Total tests: 101, passed: 101, failed: 0 |
| 6 | moon test --target js | 0 | Total tests: 101, passed: 101, failed: 0 |
| 7 | python tools/fixture_check.py | 0 | PASS 全部 fixture 哈希与来源一致 |
| 8 | python tools/mutation_check.py | 0 | all 4 mutations were detected |
| 9 | moon run cmd/moontiles（6 条断言） | 0 | CLI_ASSERT=pass (6/6) |

## 本次修复内容

1. 移除演示视频与渲染脚本（docs/demo.mp4、docs/demo.md、tools/render_demo.py）。
   其中 render_demo.py 含硬编码本机路径 C:/Users/1510/...，一并消除。
2. gzip 依赖从 moonbit-community/flate（已弃用）改用 moonbitlang/core/compress/gzip。
   该包为实验性，已在 pmtiles/moon.pkg 声明 allow-experimental-packages。
3. 变异测试改用 _build/mutants 工作目录，不再用 tempfile（受限环境会拒绝 chmod）。
4. .gitignore 增加 _coverage/。

## 回退点

- PRE_PUSH_HEAD = 505386a7233cd2779e85b10999287a2579c38d24
- 如推送后发现问题：git reset --hard 505386a

## 提交作者

- git config user.name = qqq66668
- git config user.email = qqq66668@users.noreply.github.com
