# 青禾超市 Windows 预览包

1. 把 ZIP 完整解压到一个有写入权限的目录，例如“文档”。
2. 双击 `Start-Qinhe.cmd`。首次启动会联网下载并校验官方 Java 17 与 MySQL 8.0，约 292 MB。后续启动使用本目录内已安装的运行时。
3. 程序就绪后会打开 [本机登录页](http://127.0.0.1:18080/login)。使用开发账号 `admin` 和密码 `Passw0rd!` 登录。
4. 进入“商品与分类”查看商品，或在“收银台”选取一个商品并模拟收款。随后可在“销售订单”查看记录。
5. 在启动窗口按 Enter 停止，演示数据保存在解压目录的 `.preview` 下。

适用于 Windows 10/11 x64。预览包已经构建好，无需安装 Maven、Node.js、Docker 或自行配置数据库。端口为 Web `18080` 和 MySQL `18306`，两个服务均只监听本机。系统的收款功能采用模拟交易，请使用演示数据。

如果启动提示 MySQL 所需的运行库缺失，请安装 [微软 Visual C++ x64 运行库](https://aka.ms/vc14/vc_redist.x64.exe) 后重试。启动日志在 `.preview/app.log` 和 `.preview/mysql-error.log`。

可选小程序预览：启动后，用微信开发者工具导入 `mp-weixin`，并使用有权限的测试 AppID。该构建连接同一套本机接口。手机真机需另行配置可达的 HTTPS API。

依赖下载来源为 [Eclipse Temurin](https://github.com/adoptium/temurin17-binaries/releases/tag/jdk-17.0.20.1%2B1) 和 [MySQL Community Server](https://dev.mysql.com/downloads/mysql/8.0.html)。[项目源码](https://github.com/kisushotto-osinosinobu/qinhe)。
