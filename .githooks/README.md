# Git 钩子

启用方式：

`````````sh
git config core.hooksPath .githooks
`````````

pre-commit 只做两件事：moon fmt --check，以及 python tools/fixture_check.py（重新生成 fixture 并与测试内嵌字节比对哈希）。它不跑测试——测试由 CI 的 test 作业在三个后端上跑。
