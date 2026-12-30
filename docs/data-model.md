# 阅读器数据模型 v1（T0.5）

日期：2026-12-30

状态：T0.5 数据层骨架设计基线（已生成并核对）。第 3 节字段/约束已按实际建表 SQL 复核；实际 DDL 快照见 [`evidence/T0.5_schema.sql`](evidence/T0.5_schema.sql)。

## 1. 范围

- 单一本地 SQLite 数据库，六张业务表：`book`、`chapter`、`position`、`bookmark`、`highlight`、`setting`。
- **不建 FTS5 虚表或全文索引**：按第 7 节冲突裁决，书名搜索与书内全文搜索不交付（T2.2 / T3.9 取消）。
- **不建批注、笔记、标签表/字段**：v1.0 不做批注与笔记/标签管理（T3.8 的“单色、无批注”）。`highlight.style` 仅区分普通高亮与下划线；颜色不落库，由主题统一决定。
- 本阶段只建库、读写与验证，不实现导入、解析、渲染、书签/高亮交互、设置界面或任何业务页面。
- 不写种子数据、不建触发器、不建视图、不启用 FTS5、不存网络或用户账号信息。

## 2. 通用约定

- 存储引擎：SQLite；客户端与生成器：`drift 2.36.0`、`drift_flutter 0.3.1`；`drift_dev 2.36.0` + `build_runner 2.17.2` 只参与代码生成。
- `schemaVersion = 1`；新库在 `onCreate` 中一次性建六表及约束；没有破坏性迁移、不自动删库。
- 每次打开连接时执行 `PRAGMA foreign_keys = ON`；外键为真实约束，删除主记录时按声明级联。
- 业务 ID 用调用方生成的 UUID 字符串；所有表用应用侧 ID，不使用 SQLite `AUTOINCREMENT`。
- 时间用 Drift `dateTime()` 以 UTC Unix 秒（INTEGER）存储；调用方传 `DateTime.utc(...)`。Drift 读回的是表示同一时刻的本地时区 `DateTime`，比较/断言用 `.toUtc()`。
- 字符位置从 0 开始：`paragraph_index` 是章节内段落序号，`char_offset` 是段落内 UTF-16 字符偏移。**位置不使用页码、百分比或屏幕坐标存储**。高亮范围约定为 `[start, end)`（起点包含、终点不包含），起止均在同一个章节内。
- 列举型字段在库中存小写名称字符串：`book.format ∈ {epub, pdf, txt}`；`highlight.style ∈ {highlight, underline}`。
- 所有文本字段非空时使用非空约束；可空字段仅在语义确实未知/不存在时可空（`author`、`cover_path`、`last_opened_at`）。
- 下文标出的文本长度范围同时由 Drift `withLength` 与建表 SQL 的 `CHECK (length(...) BETWEEN ...)` 强制；可空文本在 CHECK 中放行 `NULL`。
- 表名、列名使用 snake_case；Drift 行类使用单数大驼峰（`Book`、`Chapter`、`Position`、`Bookmark`、`Highlight`、`Setting`）。

## 3. 表定义

### 3.1 `book`（书籍元数据）

| 列 | SQL 类型 | 空 | 约束/说明 |
|---|---|---|---|
| `id` | TEXT | 否 | 主键；长度 1–64 |
| `title` | TEXT | 否 | 书名/显示标题；长度 1–512 |
| `author` | TEXT | 是 | 作者；未知为 NULL |
| `format` | TEXT | 否 | `epub` / `pdf` / `txt` |
| `file_path` | TEXT | 否 | 导入后本地文件路径；长度 1–2048；不保证跨设备有效 |
| `file_hash` | TEXT | 否 | 内容哈希（如 SHA-256）；唯一；长度 1–128；用于重复导入识别 |
| `file_size` | INTEGER | 否 | 原文件字节数，≥ 0 |
| `cover_path` | TEXT | 是 | 本地封面路径；长度 1–2048（非空时） |
| `added_at` | INTEGER | 否 | 加入书架时间（UTC） |
| `last_opened_at` | INTEGER | 是 | 最近打开时间（UTC）；未打开为 NULL，用于最近阅读排序 |

约束：主键 `id`；唯一约束 `file_hash`；`file_size >= 0`；`title`、`file_path`、`format` 均非空。书架按 `last_opened_at` 倒序（NULL 排后）属于后续查询逻辑，本阶段不预置额外非唯一索引。

### 3.2 `chapter`（章节索引）

| 列 | SQL 类型 | 空 | 约束/说明 |
|---|---|---|---|
| `id` | TEXT | 否 | 主键；长度 1–64 |
| `book_id` | TEXT | 否 | 外键 → `book.id`，`ON DELETE CASCADE` |
| `chapter_index` | INTEGER | 否 | 书内顺序，0 起，≥ 0 |
| `title` | TEXT | 否 | 章标题；无标题时由调用方给占位；长度 1–512 |
| `content` | TEXT | 否 | 规范化为纯文本的章节正文；空章节允许为空字符串 |
| `char_count` | INTEGER | 否 | 正文字符数缓存，≥ 0 |

约束：主键 `id`；唯一 `(book_id, chapter_index)`；按 `book_id` 级联删除。目录跳转、章节正文与字符计数均以该行为单位。PDF 的文本层在后续统一文档模型任务中映射为章节/段落；扫描版 PDF 不在文字标注支持范围内。

### 3.3 `position`（每本书的阅读位置）

| 列 | SQL 类型 | 空 | 约束/说明 |
|---|---|---|---|
| `book_id` | TEXT | 否 | **主键**；外键 → `book.id`，`ON DELETE CASCADE`；每本书至多一条 |
| `chapter_id` | TEXT | 否 | 外键 → `chapter.id`，`ON DELETE CASCADE` |
| `paragraph_index` | INTEGER | 否 | 所在段落，0 起，≥ 0 |
| `char_offset` | INTEGER | 否 | 段内 UTF-16 字符偏移，0 起，≥ 0 |
| `updated_at` | INTEGER | 否 | 最后写入时间（UTC） |

写入策略（后续任务）：同一 `book_id` 以主键做插入或更新，保证一本书记录唯一。位置锚点只由章节 + 段落 + 字符偏移组成，重排字体/字号/页边距不会改变锚点。

### 3.4 `bookmark`（书签）

| 列 | SQL 类型 | 空 | 约束/说明 |
|---|---|---|---|
| `id` | TEXT | 否 | 主键；长度 1–64 |
| `book_id` | TEXT | 否 | 外键 → `book.id`，`ON DELETE CASCADE` |
| `chapter_id` | TEXT | 否 | 外键 → `chapter.id`，`ON DELETE CASCADE` |
| `paragraph_index` | INTEGER | 否 | ≥ 0 |
| `char_offset` | INTEGER | 否 | ≥ 0 |
| `excerpt` | TEXT | 否 | 书签处文本快照，可为空字符串；仅用于展示，不回转写正文 |
| `created_at` | INTEGER | 否 | 创建时间（UTC） |

约束：主键 `id`；唯一 `(book_id, chapter_id, paragraph_index, char_offset)`，同一本书同一位置不重复存书签；书删除时级联清理。恢复时由外部按章节与字符偏移定位。

### 3.5 `highlight`（下划线与高亮）

| 列 | SQL 类型 | 空 | 约束/说明 |
|---|---|---|---|
| `id` | TEXT | 否 | 主键；长度 1–64 |
| `book_id` | TEXT | 否 | 外键 → `book.id`，`ON DELETE CASCADE` |
| `chapter_id` | TEXT | 否 | 外键 → `chapter.id`，`ON DELETE CASCADE` |
| `start_paragraph` | INTEGER | 否 | 起始段落，0 起，≥ 0 |
| `start_offset` | INTEGER | 否 | 起始段内偏移，0 起，≥ 0 |
| `end_paragraph` | INTEGER | 否 | 结束段落，0 起，≥ 0 |
| `end_offset` | INTEGER | 否 | 结束段内偏移，0 起，≥ 0；语义为右开区间 |
| `excerpt` | TEXT | 否 | 选中文本快照，可为空字符串；仅用于展示与核对 |
| `style` | TEXT | 否 | `highlight`（高亮）或 `underline`（下划线）；不含颜色 |
| `created_at` | INTEGER | 否 | 创建时间（UTC） |

约束：主键 `id`；四个锚点列均 ≥ 0；表级检查保证结束锚点不早于起始锚点（`end_paragraph > start_paragraph`，或同段时 `end_offset >= start_offset`）；`book_id`/`chapter_id` 级联删除。**没有 note/annotation、color、tag 字段。** 高亮起止必须在同一 `chapter_id` 内；相邻/重叠区间允许存在，由后续应用层决定合并或拆分。

### 3.6 `setting`（键值设置）

| 列 | SQL 类型 | 空 | 约束/说明 |
|---|---|---|---|
| `key` | TEXT | 否 | 主键；长度 1–128；例如 `theme`、`typography` |
| `value_json` | TEXT | 否 | 非空 JSON 文本；键值结构的合法性由应用层写入前校验 |

本阶段不预置任何默认设置行；空表是合法初始状态。字体、字号、行距、段距、页边距、主题、翻页方式等均按设置键后续写入，不另建表。

## 4. 关系与级联

```text
book 1 ──< chapter 1 ──< position (每书至多 1 条，挂在某个 chapter)
  │             ├──< bookmark
  │             └──< highlight
  └──< 以上全部随 book 删除而级联删除
setting（独立）
```

- `PRAGMA foreign_keys = ON` 必须在每个连接上生效；关闭外键时 SQLite 不会执行级联。
- `book_id` 与 `chapter_id` 的归属一致性：两列各自有外键；外键只保证被引用的 `book` 和 `chapter` 行存在，不自动保证 `chapter.book_id == bookmark.book_id`。应用层写入必须从同一本书的章节派生，测试覆盖合法写入。
- 删除一本书后：该书的 `chapter`、`position`、`bookmark`、`highlight` 全部消失；`setting` 与其它书不受影响。

## 5. 建库、重启与幂等

- `AppDatabase` 是 `@DriftDatabase(tables: [Books, Chapters, Positions, Bookmarks, Highlights, Settings])`；`schemaVersion=1`。
- `onCreate` 使用 Drift 的 `createAll()` 生成六张表和约束/索引；`beforeOpen` 每次连接设置 `PRAGMA foreign_keys = ON`。
- 打开新文件时自动建库；再次启动或关闭后重开同一文件由 Drift 的 `user_version` 判断不重复执行 `onCreate`。验收测试用同一文件路径先后打开两个数据库实例，验证六张表仍只有六张、版本为 1、数据仍在。
- 不执行 `DROP TABLE`；不重建已有库；不预置设置或示例书。空库中六表各 0 行且可正常查询。

### 5.1 实际生成 SQL 核对

- `sqlite_master` 实测只有六张业务表（无 FTS5、无视图、无触发器）；每表的非空、主键、外键 `ON DELETE CASCADE`、`UNIQUE`、枚举/非负/范围顺序及文本长度 CHECK 与第 3 节一致。
- 唯一约束以列内 `UNIQUE` 或表级 `UNIQUE (...)` 写入建表 SQL；**没有显式 `CREATE INDEX`**，也没有非唯一二级索引。SQLite 为主键和唯一约束自动建立内部 `sqlite_autoindex_<table>_<n>`（`book` 2 个，`chapter`/`bookmark` 各 2 个，`position`/`highlight`/`setting` 各 1 个），均 `unique=1, partial=0`。
- `setting` 的 `key` 是 SQL 关键字，长度 CHECK 中写成 `length("key")`。
- DDL 证据：在 Drift 建出的空库上查询 `sqlite_master` 得到 [`evidence/T0.5_schema.sql`](evidence/T0.5_schema.sql)（宿主测试 SQLite 3.53.4，`PRAGMA foreign_key_check` 0 行）；真机应用创建的 `reader.sqlite` 中六表 DDL 与该快照逐字相等，见 [`evidence/T0.5_reader_device_probe.txt`](evidence/T0.5_reader_device_probe.txt)；Android 运行时使用 `sqlite3` 包随包的本地库。

## 6. 不在本模型内

- 全文搜索索引、书名搜索、推荐/广告/AI 数据、账号/登录、云同步、遥测。
- 批注（annotation/note）、笔记列表、标签分类；因此没有相应列或表。
- 导入解析中间结构、EPUB 资源表、PDF 页面坐标、渲染缓存、书签/高亮合并算法。
- 进度百分比缓存字段：后续由章节 `char_count` 与位置锚点计算，或另立任务加列并走迁移。

## 7. 验收映射

| 验收点 | 可执行判定 |
|---|---|
| 表结构与数据模型文档一致 | `sqlite_master` 得到 `book / chapter / position / bookmark / highlight / setting`，逐表 `PRAGMA table_info` 对照第 3 节；无 FTS5 表（无 `*_fts*`、`sqlite_master.sql` 不含 `fts5`）；真机库与宿主 DDL 快照一致 |
| 一次写入一次读取跑通 | 自动测试用 `AppDatabase` 写入一本书、一章、位置、书签、两条高亮（highlight 与 underline 各一）与一条设置，读回字段逐项相等 |
| 重复启动不重复建表 | 文件型数据库关闭后重开，六表名称集合不变，`PRAGMA user_version = 1`，已写入数据仍在；真机连续冷启动后数据库哈希保持不变 |
| 空库不报错 | 新空库成功打开，六表行数为 0，查询正常；`PRAGMA foreign_key_check` 无行 |
| 外键与约束 | 插入无效外键失败；删除书级联清理；重复书哈希/章序号/书签锚点被拒绝；负偏移与负段落索引被拒绝；文本长度上下界与非法枚举被拒绝；高亮终点早于起点被拒绝 |
