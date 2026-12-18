# MemoIsle

纯本地的个人记录应用。像资源管理器一样用文件夹分层整理记录，记什么由你决定：
账号密码、东西放在哪、随手想到的事、清单、笔记……
支持 Android 与 iOS（Flutter）。

没有账号、没有服务器、没有统计。应用不设密码，数据不加密，请不要用它保存隐私信息。

## 结构

- **文件夹**：可以无限嵌套。首页就是根目录，顶部的路径（根目录 › 工作 › 账号）可以点任一级跳回去。
  长按文件夹可以重命名、移动、置顶、删除；同一目录下不会出现重名。
- **记录**：标题 + 正文 + 可选的字段 + 照片。长按记录可以移动、置顶、删除。
- **排序**：记录可按最近修改、创建时间或名称排列；文件夹始终按名称排列，置顶的在前。
- **搜索**：一次搜遍所有文件夹，结果显示所在位置；支持中文任意片段和多个关键词。
- **回收站**：删除的文件夹连同里面的内容整体进回收站，可以整体恢复；30 天后自动清除。

## 记录方式

- **Markdown 正文，编辑时实时显示样式**：标题变大、粗体加粗、已完成的待办划掉、标记符号变淡。
  保存的是纯文本，任何编辑器都能打开。
- **阅读模式**：已有记录先以阅读模式打开，隐藏所有标记符号，待办可以直接点击勾选；点正文进入编辑。
- **格式工具栏**（键盘上方）：撤销 / 重做、标题（再按切换级别）、粗体、斜体、删除线、待办（再按勾选）、
  列表、编号、缩进、引用、代码、分割线、插入当前时间、照片。外接键盘支持 Ctrl+B / Ctrl+I / Ctrl+Enter。
- **回车自动续写**：在列表、待办、编号、引用行按回车会续上同样的格式；在空项上按回车结束列表。
- **自动保存**：编辑中停顿片刻或离开应用即保存，没有"保存"按钮。
- **字段**：给记录加上结构化的内容。类型有文本、密码、网址、两步验证、电话、邮箱；
  "账号密码"一键添加用户名、密码、网址。
  - 修改密码时保留历史值。
  - 两步验证字段接受密钥或 `otpauth://` 链接，实时显示验证码。
  - 列表中带密码字段的记录右侧有"复制密码"按钮。
- **照片**：保存在应用目录中。

## 导入与导出

- 备份（`.memoisle`）：导出 / 恢复（合并或替换），包含文件夹层级与照片。
- 导入密码 CSV（Chrome、Edge、Safari、Firefox、Bitwarden、1Password、LastPass、KeePass）：
  放进一个新的"导入"文件夹，原来的分组变成子文件夹。
- 导出为 Markdown：按文件夹层级。
- 导出密码 CSV：可导入其他密码管理器。

## 构建与运行

需要 Flutter 3.47+（Dart 3.13+）。

```powershell
flutter pub get
dart run build_runner build      # 修改数据库表结构后重新生成 drift 代码
flutter run
flutter build apk --release --split-per-abi
```

iOS 需要在 macOS 上用 Xcode 构建（`flutter build ios`），并在 Xcode 中设置签名团队。

首次构建时，`package:sqlite3` 会通过构建钩子下载 SQLite 预编译库。

### 发布前

- 包名目前是 `com.memoisle.memoisle`：Android 在 `android/app/build.gradle.kts`，iOS 在 Xcode 的 Bundle Identifier 中修改。
- Android release 目前用 debug 密钥签名，上架前请配置自己的签名。
- 图标由应用内的矢量标志渲染：`flutter test tool/generate_icons_test.dart`，再运行 `python tool/make_icons.py`。

## 测试

```powershell
flutter test
```

覆盖：两步验证码（RFC 6238 测试向量）、文件夹层级（嵌套、同名编号、防止移入自身、删除与整体恢复）、
全文搜索、字段历史、附件清理、备份往返 / 合并 / 替换 / 截断检测、CSV 导入（分组变子文件夹）、Markdown 导出、
编辑器的格式操作与回车续写。

系统设置了 HTTP 代理时，`flutter test` 连接本地测试进程可能被代理拦截，需要让 `NO_PROXY` 包含 `127.0.0.1`。

## 目录结构

```
lib/
  core/        工具（日期、CSV、Markdown 纯文本、TOTP、临时文件）
  data/
    db/          drift 表结构（folders / records / attachments / meta）与连接
    models/      记录、字段、文件夹视图
    repositories/ 数据仓库（唯一读写入口）、附件存储
    backup/      备份格式、导入导出
  state/       Riverpod：设置、数据流
  ui/
    editor/      Markdown 实时样式控制器、回车续写、格式操作、阅读模式渲染、工具栏
    screens/     文件夹浏览、记录、搜索、设置
    widgets/     通用组件
android/ ios/  原生配置
test/          单元测试
tool/          图标生成
```
