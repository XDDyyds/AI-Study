# MySQL 中高级面试复习手册

> 面向 5 年以上后端开发，涵盖面试高频考点与深度原理
> 重点展开：MVCC + 锁 + 隔离级别 / 慢 SQL 排查 / 主从延迟 / 分库分表

---

## 目录

1. [索引原理与优化](#一索引原理与优化)
2. [事务与隔离级别](#二事务与隔离级别)
3. [MVCC 多版本并发控制](#三mvcc-多版本并发控制)
4. [锁机制详解](#四锁机制详解)
5. [慢 SQL 排查全流程](#五慢-sql-排查全流程)
6. [主从复制与延迟](#六主从复制与延迟)
7. [分库分表](#七分库分表)
8. [存储引擎与日志](#八存储引擎与日志)
9. [数据类型最佳实践](#九数据类型最佳实践)
10. [大表 DDL 不锁表方案](#十大表-ddl-不锁表方案)
11. [MySQL 8.0 新特性](#十一mysql-80-新特性)
12. [高频实战场景题](#十二高频实战场景题)

---

## 一、索引原理与优化

### 1.1 B+ 树结构与原理

InnoDB 使用 B+ 树作为索引数据结构，核心特点：

**为什么是 B+ 树而不是 B 树？**

| 对比点 | B 树 | B+ 树 |
|--------|------|-------|
| 数据存储位置 | 所有节点都存数据 | 只有叶节点存数据 |
| 非叶节点容量 | 较小（存了数据） | 更大（只存键值和指针） |
| 树高 | 相对较高 | 更矮，IO 次数更少 |
| 范围查询 | 需要中序遍历，多次随机 IO | 叶节点双向链表，顺序 IO，高效 |
| 稳定性 | 查询路径不一致 | 所有查询都到叶节点，稳定 |

**InnoDB 页大小与层高计算：**

- 默认页大小 16KB
- 假设主键 8 字节（BIGINT）+ 指针 6 字节 = 14 字节
- 每个非叶节点可存约 16384 / 14 ≈ **1170 个指针**
- 每个叶节点存约 16 条行记录（行平均 1KB）
- 三层 B+ 树可存：1170 × 1170 × 16 ≈ **2200 万行**
- 绝大多数业务表 3 次 IO 就能查到数据

### 1.2 聚簇索引与非聚簇索引

**聚簇索引（Clustered Index）：**

- 叶节点存储完整的行数据（不是指针）
- InnoDB 每张表有且只有一个聚簇索引
- 选取规则：主键 → 第一个唯一非空索引 → 隐式生成的 rowid（6 字节）
- 数据行按主键顺序物理存储，主键查询最快

**非聚簇索引（Secondary Index / 二级索引）：**

- 叶节点存储的是**主键值**，而非行数据
- 查询需要先在二级索引找到主键，再回聚簇索引查完整数据，称为**回表**
- MyISAM 的所有索引都是非聚簇的，数据文件和索引文件分离

```
聚簇索引（主键 id）：
叶节点: [id=1, name=张三, age=25, ...完整数据]

二级索引（name）：
叶节点: [name=张三, id=1]  ← 只存主键，查完整数据要回表
```

**为什么 InnoDB 推荐自增主键？**

- 自增主键保证顺序插入，每次都追加到最后的数据页
- UUID 等随机主键：插入到中间的页，频繁触发**页分裂**（一页分为两页），导致大量碎片，写入性能差
- 自增主键是整数（4~8 字节），作为二级索引的叶节点值占用空间更小

### 1.3 索引失效场景（重点）

```sql
-- 1. 对索引列使用函数或运算
SELECT * FROM t WHERE YEAR(create_time) = 2024;       -- ❌ 失效
SELECT * FROM t WHERE create_time >= '2024-01-01';     -- ✅ 有效

-- 2. 隐式类型转换（phone 字段是 varchar）
SELECT * FROM t WHERE phone = 13800138000;             -- ❌ int 转 varchar，失效
SELECT * FROM t WHERE phone = '13800138000';           -- ✅ 有效

-- 3. 左模糊 / 全模糊查询
SELECT * FROM t WHERE name LIKE '%张';                 -- ❌ 失效
SELECT * FROM t WHERE name LIKE '张%';                 -- ✅ 可走索引

-- 4. OR 条件有非索引列（name 有索引，address 无索引）
SELECT * FROM t WHERE name='张三' OR address='北京';   -- ❌ 失效
-- 解决：给 address 加索引，或改用 UNION

-- 5. NOT IN / != 通常不走索引（数据量大时优化器可能选择全表扫描）
SELECT * FROM t WHERE status != 1;                     -- 通常不走

-- 6. IS NULL / IS NOT NULL（视数据分布而定）
```

### 1.4 联合索引与最左前缀原则

假设联合索引 `(a, b, c)`：

| 查询条件 | 是否走索引 | 说明 |
|---------|-----------|------|
| WHERE a=1 | ✅ 走 a | |
| WHERE a=1 AND b=2 | ✅ 走 a,b | |
| WHERE a=1 AND b=2 AND c=3 | ✅ 走 a,b,c | |
| WHERE b=2 | ❌ 不走 | 跳过了最左列 a |
| WHERE a=1 AND c=3 | ✅ 走 a，c 不走 | 中间断了 |
| WHERE a=1 AND b>2 AND c=3 | ✅ 走 a,b，c 不走 | 范围查询后的列不走 |
| WHERE a=1 ORDER BY b | ✅ 走索引排序 | |
| WHERE a=1 ORDER BY c | ❌ b 断了，filesort | |

**原理**：B+ 树按照联合索引中列的顺序排序，跳过前面的列就无法定位到有序数据。

### 1.5 覆盖索引

查询涉及的所有列都在索引中，无需回表，称为**覆盖索引**。EXPLAIN 的 Extra 列显示 `Using index`。

```sql
-- 联合索引 (name, age)
SELECT name, age FROM t WHERE name='张三';
-- Extra: Using index  ← 覆盖索引，不回表，快！

SELECT name, age, address FROM t WHERE name='张三';
-- Extra: （无 Using index）← address 不在索引中，需回表
```

**优化技巧**：针对高频查询，设计覆盖索引，彻底避免回表。

### 1.6 索引下推（ICP，MySQL 5.6+）

```sql
-- 联合索引 (name, age)，条件：name LIKE '张%' AND age=25

-- 5.6 之前：存储引擎找出所有 name LIKE '张%' 的记录回表，Server 层再过滤 age
-- 5.6 之后 ICP：存储引擎层同时过滤 age 再回表，减少回表次数
```

EXPLAIN Extra 显示 `Using index condition` 说明 ICP 生效。

---

## 二、事务与隔离级别

### 2.1 ACID 四大特性与实现

| 特性 | 说明 | MySQL 实现机制 |
|------|------|----------------|
| **原子性（A）** | 事务全做或全不做 | undo log（回滚日志） |
| **一致性（C）** | 事务前后数据满足业务约束 | 由 A、I、D 共同保障；约束、触发器等 |
| **隔离性（I）** | 并发事务之间互不干扰 | MVCC + 锁机制 |
| **持久性（D）** | 提交后数据永久保存 | redo log + 刷盘策略 |

**注意**：一致性是目标，AID 是手段。

### 2.2 四种隔离级别

| 隔离级别 | 脏读 | 不可重复读 | 幻读 | 性能 |
|---------|------|-----------|------|------|
| READ UNCOMMITTED | ✅ 可能 | ✅ 可能 | ✅ 可能 | 最高 |
| READ COMMITTED（RC） | ❌ 不会 | ✅ 可能 | ✅ 可能 | 较高 |
| REPEATABLE READ（RR） | ❌ 不会 | ❌ 不会 | ⚠️ 部分 | 中 |
| SERIALIZABLE | ❌ 不会 | ❌ 不会 | ❌ 不会 | 最低 |

> **InnoDB 默认 RR 级别**，且通过 MVCC + Next-Key Lock 大幅减少幻读。

### 2.3 三大并发问题

**脏读**：事务 A 读到了事务 B **未提交**的数据。B 回滚后 A 读到的数据是无效的。

```
T1: UPDATE t SET balance=0 WHERE id=1;  -- 未提交
T2: SELECT balance FROM t WHERE id=1;   -- 读到 0（脏读）
T1: ROLLBACK;                           -- balance 实际仍是原值
```

**不可重复读**：同一事务内，两次读取同一行数据结果不同（另一事务修改并提交了）。

```
T1: SELECT balance FROM t WHERE id=1;  -- 读到 100
T2: UPDATE t SET balance=200 WHERE id=1; COMMIT;
T1: SELECT balance FROM t WHERE id=1;  -- 读到 200（不可重复读）
```

**幻读**：同一事务内，两次相同的范围查询，结果集行数不同（另一事务插入/删除并提交了）。

```
T1: SELECT * FROM t WHERE age=20;       -- 返回 3 行
T2: INSERT INTO t(name,age) VALUES('新人',20); COMMIT;
T1: SELECT * FROM t WHERE age=20;       -- 返回 4 行（幻读）
```

### 2.4 InnoDB RR 级别下的幻读处理（重点）

这是面试最常被深挖的点：**RR 级别下幻读并没有被完全解决**。

**快照读（普通 SELECT）：** 通过 MVCC 读取历史版本，不会看到其他事务新插入的行，不存在幻读。

**当前读（SELECT ... FOR UPDATE / FOR SHARE / INSERT / UPDATE / DELETE）：** 读取的是最新数据，此时 MVCC 不管用，靠 **Gap Lock + Next-Key Lock** 防止幻读。

```sql
-- 当前读场景：即使 RR 级别也可能产生幻读（混用快照读和当前读时）
BEGIN;
SELECT * FROM t WHERE age=20;              -- 快照读，3 行
-- 另一个事务 INSERT INTO t(age) VALUES(20); COMMIT;
SELECT * FROM t WHERE age=20 FOR UPDATE;   -- 当前读，看到 4 行！
-- 这就是 RR 下幻读的真实存在场景
```

**结论**：
- 纯快照读 → MVCC 解决幻读
- 涉及当前读 → Next-Key Lock 防止（锁住了间隙，其他事务无法插入）
- 快照读和当前读混用 → 可能出现幻读

---

## 三、MVCC 多版本并发控制

### 3.1 核心组件

**① 隐藏列（每行数据都有）**

| 隐藏列 | 大小 | 说明 |
|--------|------|------|
| `DB_TRX_ID` | 6 字节 | 最近一次修改该行的事务 ID |
| `DB_ROLL_PTR` | 7 字节 | 指向 undo log 链的回滚指针 |
| `DB_ROW_ID` | 6 字节 | 无主键时自动生成的行 ID |

**② undo log 版本链**

每次对行的修改（INSERT/UPDATE/DELETE）都会在 undo log 中生成一个旧版本记录，通过 `DB_ROLL_PTR` 串联形成版本链：

```
当前版本: [name=张三, age=30, TRX_ID=100, ROLL_PTR → ]
                                                        ↓undo log
旧版本1:  [name=张三, age=25, TRX_ID=80,  ROLL_PTR → ]
                                                        ↓undo log
旧版本2:  [name=张三, age=20, TRX_ID=50,  ROLL_PTR=NULL]
```

**③ Read View（读视图）**

执行快照读时生成，包含以下信息：

```
m_ids        : 当前活跃（未提交）的事务 ID 列表，如 [85, 90, 95]
min_trx_id   : m_ids 中最小值，如 85
max_trx_id   : 下一个要分配的事务 ID（不在 m_ids 中），如 100
creator_trx_id: 创建此 ReadView 的事务 ID
```

### 3.2 可见性判断规则

对 undo log 版本链中每个版本的 `DB_TRX_ID`（记为 `trx_id`），判断该版本对当前事务是否可见：

```
1. trx_id == creator_trx_id
   → 自己的修改，可见

2. trx_id < min_trx_id
   → 该版本在 ReadView 创建前已提交，可见

3. trx_id >= max_trx_id
   → 该版本在 ReadView 创建后才开始，不可见

4. min_trx_id <= trx_id < max_trx_id
   → 检查 trx_id 是否在 m_ids 中：
      - 不在 m_ids 中 → 该事务已提交，可见
      - 在 m_ids 中  → 该事务仍未提交，不可见，继续找 undo 链上的旧版本
```

### 3.3 RC 与 RR 的本质区别

| | RC | RR |
|----|----|----|
| ReadView 生成时机 | **每次 SELECT 都生成新的** | **事务第一次 SELECT 时生成，后续复用** |
| 效果 | 每次读都能看到最新已提交数据 | 整个事务期间看到的数据一致（快照） |

**示例：**

```
初始：age=20，已提交

事务 T1 开始（RR）
  → T1 第一次 SELECT：生成 ReadView，读到 age=20

事务 T2：UPDATE age=25; COMMIT;

  T1 第二次 SELECT（RR）：复用原 ReadView，仍读到 age=20  ← 可重复读
  T1 第二次 SELECT（RC）：生成新 ReadView，读到 age=25   ← 不可重复读
```

### 3.4 MVCC 与锁的关系

- **快照读**（普通 SELECT）：走 MVCC，不加锁，读写不互斥
- **当前读**（SELECT FOR UPDATE 等）：加锁，不走 MVCC

MVCC 的本质是**用空间换并发**：保存历史版本，让读不阻塞写，写不阻塞读。

---

## 四、锁机制详解

### 4.1 锁的分类体系

```
按粒度：全局锁 → 表锁 → 行锁 → 页锁（BDB 引擎）

按模式：共享锁（S Lock / 读锁） vs 排他锁（X Lock / 写锁）
        意向共享锁（IS）vs 意向排他锁（IX）—— 表级，用于加行锁前的意向申请

行锁类型（InnoDB）：
  - 记录锁（Record Lock）
  - 间隙锁（Gap Lock）
  - 临键锁（Next-Key Lock）= 记录锁 + Gap Lock
  - 插入意向锁（Insert Intention Lock）
```

### 4.2 InnoDB 行锁类型详解

**记录锁（Record Lock）：**

锁住索引中的一条记录（不是行！是索引记录）。

```sql
-- 主键等值查询，加记录锁
SELECT * FROM t WHERE id=5 FOR UPDATE;
-- 锁住 id=5 这一条记录
```

**间隙锁（Gap Lock）：**

锁住两个索引记录之间的间隙，不包含记录本身。**目的是防止其他事务在间隙中插入数据**。

```
假设索引中有 id: 1, 5, 10
Gap Lock 示例：
  (1, 5) 间隙、(5, 10) 间隙、(10, +∞) 间隙
  
SELECT * FROM t WHERE id=7 FOR UPDATE;
-- id=7 不存在，锁住 (5, 10) 间隙，防止插入 6、7、8、9
```

**特别注意**：Gap Lock 在 RR 级别下才有，RC 级别没有 Gap Lock。

**临键锁（Next-Key Lock）：**

= 记录锁 + 记录前面的 Gap Lock，是 **InnoDB 默认的行锁方式**。

```
索引记录：1, 5, 10
Next-Key Lock 范围：(-∞,1], (1,5], (5,10], (10,+∞)
                         ↑       ↑      ↑
                    含记录本身和前面的间隙
```

**Next-Key Lock 的退化规则（重要！面试常考）：**

| 查询类型 | 加锁情况 |
|---------|---------|
| 主键等值查询，记录存在 | 退化为记录锁 |
| 主键等值查询，记录不存在 | 退化为 Gap Lock |
| 主键范围查询 | Next-Key Lock |
| 唯一索引等值查询，记录存在 | 退化为记录锁 |
| 非唯一索引等值查询 | Next-Key Lock + Gap Lock |

### 4.3 锁的兼容矩阵

| | S（读锁） | X（写锁） |
|----|----|----|
| **S（读锁）** | ✅ 兼容 | ❌ 冲突 |
| **X（写锁）** | ❌ 冲突 | ❌ 冲突 |

Gap Lock 之间**不互斥**（多个事务可以同时持有同一个 Gap Lock），但 Gap Lock 会阻塞 Insert。

### 4.4 死锁

**死锁条件**：两个事务互相持有对方需要的锁，且都在等待。

```sql
-- 事务 T1
BEGIN;
UPDATE t SET age=1 WHERE id=1;  -- 持有 id=1 的锁
UPDATE t SET age=1 WHERE id=2;  -- 等待 id=2 的锁 ← 被 T2 持有

-- 事务 T2（同时执行）
BEGIN;
UPDATE t SET age=1 WHERE id=2;  -- 持有 id=2 的锁
UPDATE t SET age=1 WHERE id=1;  -- 等待 id=1 的锁 ← 被 T1 持有
-- 死锁！
```

**InnoDB 死锁检测与处理：**

- `innodb_deadlock_detect=ON`（默认开启）：检测到死锁后自动回滚**代价较小**的事务
- 被回滚的事务收到 ERROR 1213 (40001): Deadlock found
- `innodb_lock_wait_timeout`（默认 50 秒）：等锁超时后回滚

**死锁排查：**

```sql
-- 查看最近一次死锁信息
SHOW ENGINE INNODB STATUS\G  -- 找 LATEST DETECTED DEADLOCK 段

-- 查看当前锁等待（MySQL 8.0+）
SELECT * FROM performance_schema.data_locks;
SELECT * FROM performance_schema.data_lock_waits;
```

**死锁预防策略：**

1. **固定加锁顺序**：多个事务操作多行时按相同顺序加锁（如都按 id 从小到大）
2. **减少事务粒度**：拆分大事务，缩短持锁时间
3. **加锁要走索引**：SELECT FOR UPDATE 没有索引会加表锁，大幅增加死锁概率
4. **使用乐观锁**：业务允许时用版本号代替悲观锁

### 4.5 表锁与元数据锁（MDL）

**表锁（Table Lock）：**

- MyISAM 默认使用，粒度粗但开销小
- InnoDB 一般不主动加表锁，除非 `LOCK TABLES` 显式加

**元数据锁（MDL，Metadata Lock）：**

- MySQL 5.5 引入，自动加，**不需要显式调用**
- 保护表结构（元数据），防止 DDL 和 DML 并发冲突
- 读操作加 MDL 读锁，DDL（ALTER TABLE 等）加 MDL 写锁
- MDL 写锁需要等所有 MDL 读锁释放 → **长事务 + DDL 会导致表被锁住！**

```sql
-- 排查 MDL 锁等待（MySQL 5.7+）
SELECT * FROM performance_schema.metadata_locks;

-- 找出持有 MDL 锁的长事务
SELECT * FROM information_schema.INNODB_TRX WHERE time > 60;
```

---

## 五、慢 SQL 排查全流程

### 5.1 开启慢查询日志

```sql
-- 查看配置
SHOW VARIABLES LIKE 'slow_query%';
SHOW VARIABLES LIKE 'long_query_time';

-- 动态开启（重启后失效，需写入 my.cnf 永久生效）
SET GLOBAL slow_query_log = ON;
SET GLOBAL long_query_time = 1;        -- 超过 1 秒记入慢查询日志
SET GLOBAL log_queries_not_using_indexes = ON;  -- 未走索引的也记录

-- my.cnf 永久配置
[mysqld]
slow_query_log = 1
slow_query_log_file = /var/log/mysql/slow.log
long_query_time = 1
log_queries_not_using_indexes = 1
```

**用 pt-query-digest 分析慢查询日志（推荐）：**

```bash
pt-query-digest /var/log/mysql/slow.log \
  --limit 20          \  # 显示 Top 20
  --since '1h'        \  # 最近 1 小时
  > slow_report.txt
```

### 5.2 EXPLAIN 执行计划详解

```sql
EXPLAIN SELECT * FROM orders o
JOIN users u ON o.user_id = u.id
WHERE o.status = 1 AND u.city = '北京'
ORDER BY o.create_time DESC
LIMIT 10;
```

**关键字段解析：**

| 字段 | 说明 | 优化目标 |
|------|------|---------|
| `id` | 查询序号，id 相同从上到下执行，id 不同大的先执行 | — |
| `select_type` | SIMPLE/PRIMARY/SUBQUERY/DERIVED/UNION | — |
| `type` | 访问类型（见下方详解） | 至少达到 range |
| `possible_keys` | 可能用到的索引 | — |
| `key` | 实际用到的索引，NULL 表示没走索引 | 不为 NULL |
| `key_len` | 使用索引的字节数，越小越精准 | — |
| `rows` | 预估扫描行数 | 越小越好 |
| `filtered` | 满足条件的行占比（%） | 越大越好 |
| `Extra` | 额外信息（见下方详解） | 看关键词 |

**type 访问类型（性能从高到低）：**

```
system > const > eq_ref > ref > fulltext > ref_or_null >
index_merge > unique_subquery > index_subquery >
range > index > ALL
```

| type | 说明 | 场景 |
|------|------|------|
| `system` | 表只有一行 | 系统表 |
| `const` | 主键或唯一索引等值查询 | WHERE id=1 |
| `eq_ref` | 联表时被驱动表走主键/唯一索引 | JOIN ON 主键 |
| `ref` | 非唯一索引等值查询 | WHERE name='张三'（name 有索引）|
| `range` | 索引范围扫描 | WHERE id > 100 |
| `index` | 全索引扫描（比 ALL 好，不回表） | SELECT id FROM t |
| `ALL` | 全表扫描 | 无索引，**需优化** |

**Extra 关键字解读：**

| Extra | 说明 | 是否需要优化 |
|-------|------|-------------|
| `Using index` | 覆盖索引，不回表 | ✅ 好 |
| `Using index condition` | 索引下推（ICP） | ✅ 好 |
| `Using where` | Server 层过滤（存储引擎返回后再过滤） | 一般 |
| `Using filesort` | 文件排序，无法利用索引排序 | ⚠️ 需优化 |
| `Using temporary` | 使用了临时表（GROUP BY/DISTINCT/UNION） | ⚠️ 需优化 |
| `Using join buffer` | JOIN 无索引，使用 join buffer | ⚠️ 被驱动表加索引 |

### 5.3 SQL 优化具体手段

**避免全表扫描：**

```sql
-- ❌ 索引列做运算
WHERE YEAR(create_time) = 2024
-- ✅ 改写为范围查询
WHERE create_time >= '2024-01-01' AND create_time < '2025-01-01'
```

**ORDER BY 利用索引避免 filesort：**

```sql
-- 联合索引 (status, create_time)
SELECT * FROM orders WHERE status=1 ORDER BY create_time DESC;
-- ✅ 走索引排序，无 filesort

SELECT * FROM orders WHERE status=1 ORDER BY amount DESC;
-- ❌ amount 不在联合索引中，Using filesort
```

**深分页优化：**

```sql
-- ❌ 慢：扫描并丢弃 1000000 行
SELECT * FROM t ORDER BY id LIMIT 1000000, 10;

-- ✅ 方案1：游标分页（无法跳页，但性能最好）
SELECT * FROM t WHERE id > :last_id ORDER BY id LIMIT 10;

-- ✅ 方案2：子查询走覆盖索引（覆盖索引找到 id，再回表取行）
SELECT * FROM t
WHERE id >= (SELECT id FROM t ORDER BY id LIMIT 1000000, 1)
ORDER BY id LIMIT 10;

-- ✅ 方案3：延迟关联
SELECT t.* FROM t
INNER JOIN (SELECT id FROM t ORDER BY id LIMIT 1000000, 10) tmp
ON t.id = tmp.id;
```

**JOIN 优化：**

```sql
-- 小表驱动大表（MySQL 优化器通常会自动选择，但最好显式控制）
-- 被驱动表的关联字段必须有索引，否则每次匹配都要全表扫描

-- Nested Loop Join（NLJ）：驱动表逐行到被驱动表查找
-- Hash Join（MySQL 8.0+ 支持）：无索引时比 NLJ 快

-- 强制指定驱动表（调试用）
SELECT /*+ STRAIGHT_JOIN */ * FROM small_table s JOIN big_table b ON s.id=b.sid;
```

**COUNT 优化：**

```sql
-- InnoDB 的 COUNT(*) 需要全表扫描（MVCC 机制）
-- 优化1：走最小的二级索引（优化器通常会自动选择）
EXPLAIN SELECT COUNT(*) FROM t;  -- 看 key 列

-- 优化2：冗余计数表（写时维护）
INSERT INTO t_count(tbl, cnt) VALUES('orders', 0)
  ON DUPLICATE KEY UPDATE cnt=cnt+1;

-- 优化3：Redis 计数 + 定期校正
```

### 5.4 慢查询排查完整 SOP

```
1. 发现问题
   ├── 监控告警（响应时间 P99/P999 升高）
   ├── 慢查询日志（long_query_time > 1s）
   └── pt-query-digest 分析 Top N 慢 SQL

2. 定位 SQL
   └── EXPLAIN 分析执行计划
       ├── type = ALL → 缺索引或索引失效
       ├── Extra: Using filesort → 排序未走索引
       ├── Extra: Using temporary → GROUP BY/DISTINCT 优化
       └── rows 远大于实际结果行数 → 选择性差，考虑复合索引

3. 优化方向
   ├── 加索引 / 调整联合索引列顺序
   ├── SQL 改写（避免函数、改写子查询、分页优化）
   ├── 数据量过大 → 归档历史数据 / 分区表
   └── 缓存热点数据到 Redis

4. 验证上线
   ├── 开发/测试环境验证 EXPLAIN
   ├── 生产环境灰度（影子表 / 读影子）
   └── 监控上线后 QPS / RT 变化
```

---

## 六、主从复制与延迟

### 6.1 主从复制原理

```
主库（Master）                         从库（Slave）
    │                                      │
    │ 1. 写操作写入 binlog ─────────────→  IO Thread
    │    (二进制日志)                       │ 2. 拉取 binlog
    │                                      ↓
    │                                   relay log（中继日志）
    │                                      │
    │                                      ↓ SQL Thread
    │                                   3. 重放 relay log
    │                                      │
    │                                   从库数据更新
```

**详细流程：**

1. 主库事务提交，将 DML/DDL 写入 **binlog**
2. 从库的 **IO Thread** 与主库建立连接，请求并拉取新的 binlog，写入本地 **relay log**
3. 从库的 **SQL Thread** 读取 relay log，在从库上**重放**（replay）这些操作

**binlog 格式：**

| 格式 | 说明 | 优缺点 |
|------|------|--------|
| STATEMENT | 记录 SQL 语句原文 | 日志小，但函数/存储过程可能不一致 |
| ROW | 记录每行数据的变化 | 日志大，但完全准确，**推荐** |
| MIXED | 自动选择 | 折中方案 |

### 6.2 复制类型

**异步复制（默认）：**

主库写入 binlog 后立即返回给客户端，**不等待**从库确认。主库宕机时可能丢失已返回但从库未收到的数据。

**半同步复制（Semi-sync，推荐生产使用）：**

主库写入 binlog 后，**至少等一个从库**写入 relay log 并回 ACK，才返回给客户端。牺牲少量延迟换取数据安全。

```sql
-- 主库安装插件
INSTALL PLUGIN rpl_semi_sync_master SONAME 'semisync_master.so';
SET GLOBAL rpl_semi_sync_master_enabled = 1;
SET GLOBAL rpl_semi_sync_master_timeout = 1000;  -- 超时 1s 降级为异步
```

**全同步复制（Group Replication / MGR）：**

基于 Paxos 协议，所有节点确认后才提交。强一致但延迟高。

### 6.3 主从延迟原因与排查

**查看延迟：**

```sql
-- 在从库执行
SHOW SLAVE STATUS\G
-- 关注：Seconds_Behind_Master（延迟秒数）
-- 关注：Master_Log_File 和 Relay_Master_Log_File（是否相同）
-- 关注：Read_Master_Log_Pos 和 Exec_Master_Log_Pos（差值越大延迟越严重）
```

**常见延迟原因：**

| 原因 | 说明 |
|------|------|
| 大事务 | 主库一个大事务执行 30 秒，从库也要执行 30 秒 |
| DDL 操作 | ALTER TABLE 等 DDL 在从库串行执行 |
| 从库性能差 | 从库机器配置低于主库，或存在慢查询 |
| 单线程复制 | 5.6 之前 SQL Thread 是单线程，无法并行 |
| 网络延迟 | IO Thread 拉取 binlog 慢 |
| 写入量大 | 主库 TPS 超过从库回放能力 |

**并行复制（解决单线程瓶颈）：**

```sql
-- MySQL 5.7+ 推荐配置
slave_parallel_type = LOGICAL_CLOCK   -- 基于组提交的并行复制，效果最好
slave_parallel_workers = 8            -- 并行线程数（建议 = CPU 核数）
slave_preserve_commit_order = 1       -- 保证从库提交顺序与主库一致
```

**大事务拆分：**

```sql
-- ❌ 一次更新 100 万行
UPDATE orders SET status=2 WHERE create_time < '2023-01-01';

-- ✅ 分批更新，减少主从延迟
REPEAT
  UPDATE orders SET status=2
  WHERE create_time < '2023-01-01' AND status=1
  LIMIT 1000;
  SELECT SLEEP(0.1);   -- 适当休眠，让从库追上
UNTIL ROW_COUNT() = 0 END REPEAT;
```

### 6.4 主从延迟下的业务应对

```
策略1：强制读主库
  适用：写完立即读（如下单后查订单状态）
  实现：读写分离中间件（ProxySQL 等）支持 hint：
  SELECT /*+ READ_FROM_MASTER */ * FROM orders WHERE id=?;

策略2：等待从库追上
  适用：可接受短暂等待
  实现：查询前检查 Seconds_Behind_Master，超过阈值走主库

策略3：缓存
  适用：写后立即读的热点数据
  实现：写操作同时更新 Redis，读操作先查 Redis

策略4：半同步复制 + 读主库
  适用：对一致性要求极高的场景
```

---

## 七、分库分表

### 7.1 什么时候需要分库分表？

**分表时机参考指标：**

- 单表行数超过 **500 万～1000 万**，且持续增长
- 查询响应时间持续升高，加索引已无明显效果
- 单库 QPS 超过 **3000～5000**（视机器配置），写入成为瓶颈

**优先考虑的其他方案（分库分表是最后手段）：**

1. 查询优化 + 索引优化
2. 增加缓存（Redis）
3. 读写分离（主库写，从库读）
4. 归档历史数据（将冷数据迁移到历史表）
5. 升级硬件（SSD、更大内存）

### 7.2 垂直拆分 vs 水平拆分

**垂直分表（拆列）：**

将一张大宽表按**使用频率**拆成主表 + 扩展表，减少单行数据量，热数据页能缓存更多行。

```sql
-- 原始 orders 表（含大字段）
-- id, user_id, amount, status, create_time, remark(TEXT), attachment(BLOB)...

-- 垂直拆分后：
-- orders（高频访问）: id, user_id, amount, status, create_time
-- orders_detail（低频访问）: id, order_id, remark, attachment
```

**垂直分库（拆业务）：**

按业务领域将表拆到不同数据库，实现**业务解耦**。

```
单体库 → 用户库(users, addresses) + 订单库(orders) + 商品库(products)
```

优点：减轻单库压力，业务团队独立维护，技术选型灵活  
缺点：跨库 JOIN 消失，分布式事务变复杂

**水平分表（拆行）：**

按某种规则将同一张表的数据分散到多张表/库。

| 分片策略 | 规则 | 适用场景 | 缺点 |
|---------|------|---------|------|
| Hash 取模 | user_id % N | 数据均匀分布 | 扩容时需要迁移数据 |
| Range 范围 | id [0-100万) 到表1 | 顺序查询方便 | 可能有热点 |
| 一致性 Hash | 虚拟节点减少迁移量 | 需要扩容 | 实现复杂 |
| 时间分片 | 按年/月建表 | 时序数据、日志 | 跨时间范围查询麻烦 |

### 7.3 分片键选择原则

1. **尽量用业务唯一 ID**（如 user_id、order_id）作为分片键
2. **避免热点**：user_id 比 create_time 更均匀
3. **查询覆盖**：分片键要出现在最常用的查询条件中，否则需要散射查询（查所有分片）
4. **一旦确定不要更改**：分片键变更意味着全量数据迁移

### 7.4 分库分表带来的问题与解决方案

**① 跨分片 JOIN**

```
问题：SELECT o.*, u.name FROM orders o JOIN users u ON o.user_id = u.id
      orders 和 users 在不同库，无法 JOIN

解决：
  a. 冗余字段：在 orders 表冗余 user_name，避免 JOIN
  b. 全局表（字典表）：小表在每个分片都保存一份（如省市区表）
  c. 业务层组装：分别查两个库，代码层拼装
  d. Elasticsearch：复杂查询走 ES
```

**② 分布式事务**

| 方案 | 原理 | 适用场景 |
|------|------|---------|
| 2PC（两阶段提交） | 协调者 + 参与者，prepare + commit | 强一致，性能差 |
| TCC | Try-Confirm-Cancel，业务层补偿 | 金融等强一致场景 |
| Saga | 拆分为本地事务序列，每步有补偿 | 长流程业务 |
| 本地消息表 | 写本地消息 + 异步消费 MQ | 最终一致，常用 |
| AT 模式（Seata） | 自动生成 undo，框架处理补偿 | 易用，有侵入 |

**③ 全局唯一 ID**

```
方案1：数据库号段（Leaf-segment）
  每次从 DB 取一批号段（如 1000 个 id），内存分配，减少 DB 访问
  
方案2：雪花算法（Snowflake）
  64位 = 1位符号 + 41位时间戳(ms) + 10位机器ID + 12位序列号
  每毫秒可生成 4096 个 ID，趋势递增，适合分布式
  
方案3：UUID
  随机，无序，不适合作为 MySQL 主键（B+树频繁页分裂）
```

**④ 分页排序（散射查询）**

```
SELECT * FROM t ORDER BY create_time DESC LIMIT 0, 20

→ 向 N 个分片各发：SELECT * FROM t ORDER BY create_time DESC LIMIT 0, 20
→ 内存中合并 N*20 条数据，再取前 20 条

深分页时代价极高（LIMIT 10000, 20 → 每个分片取 10020 条）
优化：
  a. 禁止深分页（限制最多翻 N 页）
  b. 游标分页（记录上次最后一条的 create_time + id）
  c. ES 承担搜索职责，MySQL 只做数据存储
```

### 7.5 推荐中间件

| 中间件 | 类型 | 特点 |
|--------|------|------|
| ShardingSphere-JDBC | 客户端 | 无中心化，性能好，Java 生态 |
| ShardingSphere-Proxy | 代理 | 语言无关，运维成本高 |
| MyCat | 代理 | 国内使用广，功能全 |
| Vitess | 代理 | YouTube 开源，云原生 |

---

## 八、存储引擎与日志

### 8.1 三大核心日志

**binlog（Server 层，所有引擎共有）：**

- 逻辑日志，记录 DDL + DML（不含 SELECT）
- 追加写，不覆盖，可用于主从复制、数据恢复、数据审计
- `sync_binlog=1`：每次事务提交都刷盘（最安全，性能略降）

**redo log（InnoDB 引擎层）：**

- 物理日志，记录数据页的修改（"第 X 页第 Y 偏移量改为 Z"）
- 固定大小循环写（默认 4 个文件，每个 1GB）
- 作用：WAL（Write-Ahead Logging）+ crash-safe
- `innodb_flush_log_at_trx_commit`：
  - `0`：每秒刷盘，宕机最多丢 1 秒数据
  - `1`：每次提交刷盘（默认，最安全）
  - `2`：每次提交写 page cache，每秒刷盘（OS crash 会丢数据）

**undo log（InnoDB 引擎层）：**

- 逻辑日志，记录修改前的数据（"将 age 改回 20"）
- 作用：① 事务回滚（原子性）② MVCC 版本链（隔离性）

### 8.2 两阶段提交（2PC）

确保 redo log 和 binlog 的一致性，防止 MySQL 宕机后出现数据不一致。

```
Write redo log (prepare 状态)
         ↓
Write binlog
         ↓
Write redo log (commit 状态)

崩溃恢复逻辑：
  - redo log 是 prepare，且 binlog 完整 → 提交（binlog 已写完，从库能同步）
  - redo log 是 prepare，但 binlog 不完整 → 回滚（binlog 未写完，从库无法同步）
  - redo log 是 commit → 直接提交
```

### 8.3 InnoDB 内存结构

**Buffer Pool（缓冲池）：**

- 缓存数据页（16KB/页）和索引页，减少磁盘 IO
- 改进 LRU 算法：分 young 区（5/8）和 old 区（3/8），防止全表扫描污染热数据
- 新读入的页先放 old 区头部，1 秒后再次访问才晋升到 young 区

```sql
-- Buffer Pool 命中率（生产应 > 99%）
SHOW GLOBAL STATUS LIKE 'Innodb_buffer_pool_%';
-- 命中率 = (Innodb_buffer_pool_read_requests - Innodb_buffer_pool_reads)
--           / Innodb_buffer_pool_read_requests * 100%
```

---

## 九、数据类型最佳实践

### 9.1 整数类型

| 类型 | 字节 | 有符号范围 | 无符号范围 | 推荐场景 |
|------|------|-----------|-----------|---------|
| TINYINT | 1 | -128~127 | 0~255 | 状态、标志位 |
| SMALLINT | 2 | -32768~32767 | 0~65535 | 年份、小数量 |
| MEDIUMINT | 3 | -8M~8M | 0~16M | — |
| INT | 4 | -2.1B~2.1B | 0~4.3B | 通用主键（够用优先） |
| BIGINT | 8 | ±9.2×10¹⁸ | 0~1.8×10¹⁹ | 分布式 ID、大数量 |

### 9.2 字符串类型

| 类型 | 存储 | 特点 | 适用场景 |
|------|------|------|---------|
| CHAR(N) | 固定 N 字符 | 定长，空格填充，查询快 | MD5、手机号、身份证 |
| VARCHAR(N) | 实际长度 + 1/2 字节 | 变长，节省空间 | 名称、描述等变长字段 |
| TEXT | 最大 65535 字节 | 不能设 DEFAULT，影响内存 | 长文本，尽量独立表 |
| BLOB | 最大 65535 字节 | 二进制，不走字符集 | 二进制数据（不推荐存 DB）|

**VARCHAR 长度选择：**
- MySQL 5.0+ 中 VARCHAR(N) 的 N 是字符数，不是字节数
- utf8mb4 每个字符最多 4 字节，VARCHAR(255) 最大 255×4=1020 字节
- **65535 字节限制**是一行所有列的总和，TEXT/BLOB 不占行内空间（存指针）

### 9.3 时间类型

| 类型 | 字节 | 范围 | 时区 | 推荐场景 |
|------|------|------|------|---------|
| DATETIME | 8 | 1000-01-01 ~ 9999-12-31 | 不受时区影响 | **通用推荐** |
| TIMESTAMP | 4 | 1970-01-01 ~ 2038-01-19 | 存 UTC，显示按时区转 | 国际化应用、有时区需求 |
| DATE | 3 | 1000-01-01 ~ 9999-12-31 | — | 只需日期 |
| TIME | 3 | -838:59:59 ~ 838:59:59 | — | 时间段 |

**TIMESTAMP 2038 年问题**：TIMESTAMP 使用 4 字节 Unix 时间戳，最大值是 2038-01-19 03:14:07，新系统应使用 DATETIME。

### 9.4 金额字段

```sql
-- ❌ 绝对禁止用浮点数
amount FLOAT            -- 0.1 + 0.2 = 0.30000000000004
amount DOUBLE           -- 精度丢失，金融场景不可接受

-- ✅ 必须用 DECIMAL
amount DECIMAL(15, 2)   -- 最多 15 位数字，其中 2 位小数
                        -- 支持精确计算

-- ✅ 或存整数（分）
amount_fen BIGINT       -- 存分，显示时 /100，彻底避免小数问题
```

---

## 十、大表 DDL 不锁表方案

### 10.1 Online DDL（MySQL 5.6+）

```sql
-- 语法：ALTER TABLE t ADD COLUMN ... ALGORITHM=? LOCK=?
-- ALGORITHM: INPLACE（不重建表，在线）/ COPY（重建表，锁表）/ INSTANT（8.0+，瞬间完成）
-- LOCK: NONE（不加锁）/ SHARED（只读）/ EXCLUSIVE（读写均锁）

-- 示例：在线加索引（不锁表）
ALTER TABLE orders
ADD INDEX idx_user_id (user_id),
ALGORITHM=INPLACE, LOCK=NONE;

-- 示例：在线加列（MySQL 8.0 INSTANT，毫秒完成）
ALTER TABLE orders
ADD COLUMN remark VARCHAR(500) DEFAULT NULL,
ALGORITHM=INSTANT;
```

**哪些操作支持 INPLACE / INSTANT？**

| DDL 类型 | 是否支持在线 |
|---------|------------|
| 加索引（非全文） | ✅ INPLACE |
| 删除索引 | ✅ INPLACE |
| 加列（8.0+） | ✅ INSTANT |
| 删除列 | ✅ INPLACE |
| 修改列名 | ✅ INPLACE |
| 修改列类型 | ❌ COPY（需锁表） |
| 修改字符集 | ❌ COPY |
| 加主键 | ✅ INPLACE |

### 10.2 pt-online-schema-change

Percona 工具，生产环境主流方案。

**原理（4 步）：**

1. 创建同结构的影子表 `_t_new`，加上新的列/索引
2. 在原表上加 **3 个触发器**（INSERT/UPDATE/DELETE），将增量同步到影子表
3. 全量 **copy** 原表数据到影子表（分批，可限速）
4. 数据追平后，**RENAME** 原表为 `_t_old`，影子表为 `t`，删除旧表

```bash
pt-online-schema-change \
  --host=127.0.0.1 --port=3306 \
  --user=root --password=xxx \
  --alter "ADD COLUMN remark VARCHAR(500)" \
  --execute \
  --max-load="Threads_running=50" \    # 负载限制
  --chunk-size=1000 \                   # 每次 copy 行数
  --sleep=0.1 \                         # 每批后休眠
  D=mydb,t=orders
```

**局限**：依赖触发器，触发器本身会给主库带来额外负担；不支持无主键表。

### 10.3 gh-ost（GitHub 开源，推荐）

**与 pt-osc 的关键区别**：不使用触发器，而是通过 **binlog** 获取增量，更安全、更轻量。

**架构：**

```
原表 orders                    binlog
     │                           │
     ↓ 全量 copy（分批）          ↓ 增量解析
影子表 _orders_gho  ←────────────┘
     │
     ↓ cut-over（原子 rename）
   orders（DDL 后）
```

**优势：**

- 不加触发器，对主库影响极小
- 支持**动态限速、暂停、恢复**（可随时 `kill -TERM` 暂停）
- 支持**回滚**（改名失败自动回滚）
- 可以在从库执行，主库零负担

```bash
gh-ost \
  --host=127.0.0.1 --port=3306 \
  --user=root --password=xxx \
  --database=mydb --table=orders \
  --alter="ADD COLUMN remark VARCHAR(500)" \
  --execute \
  --max-load=Threads_running=30 \
  --chunk-size=1000 \
  --ok-to-drop-table
```

---

## 十一、MySQL 8.0 新特性

### 11.1 窗口函数

```sql
-- ROW_NUMBER：每行唯一序号（不并列）
-- RANK：并列后跳号（1,1,3）
-- DENSE_RANK：并列不跳号（1,1,2）
-- LAG/LEAD：取前后 N 行的值

-- 示例：查询每个部门薪资 Top 3 员工
SELECT dept, name, salary, rk FROM (
  SELECT dept, name, salary,
    DENSE_RANK() OVER (PARTITION BY dept ORDER BY salary DESC) rk
  FROM employees
) t WHERE rk <= 3;

-- 示例：计算每日新增用户（环比）
SELECT
  date,
  new_users,
  new_users - LAG(new_users, 1) OVER (ORDER BY date) AS day_over_day
FROM daily_stats;
```

### 11.2 CTE 公共表表达式

```sql
-- 普通 CTE（提高可读性）
WITH
  high_value_orders AS (
    SELECT user_id, SUM(amount) total
    FROM orders
    WHERE status='paid'
    GROUP BY user_id
    HAVING total > 10000
  )
SELECT u.name, h.total
FROM users u
JOIN high_value_orders h ON u.id = h.user_id;

-- 递归 CTE（查询树形结构）
WITH RECURSIVE dept_tree AS (
  -- 锚定成员：根节点
  SELECT id, name, parent_id, 0 AS depth
  FROM dept WHERE parent_id IS NULL

  UNION ALL

  -- 递归成员：逐层向下
  SELECT d.id, d.name, d.parent_id, dt.depth + 1
  FROM dept d
  JOIN dept_tree dt ON d.parent_id = dt.id
)
SELECT * FROM dept_tree ORDER BY depth, id;
```

### 11.3 其他重要新特性

| 特性 | 说明 |
|------|------|
| **原子 DDL** | DDL 失败可回滚，不会留下半成功的中间状态 |
| **不可见索引** | `ALTER TABLE t ALTER INDEX idx INVISIBLE`，对优化器隐藏，可用于安全上线/下线索引 |
| **降序索引** | `INDEX idx(a ASC, b DESC)`，ORDER BY 混合方向时避免 filesort |
| **Hash Join** | 无索引 JOIN 时自动使用，远优于 Block Nested Loop |
| **并行查询** | 8.0.14+ 部分查询支持并行执行 |
| **utf8mb4 默认** | 完整 Unicode，支持 emoji 等 4 字节字符；旧版 utf8 是假的（最多 3 字节）|
| **角色管理** | `CREATE ROLE`，权限批量授予更方便 |

---

## 十二、高频实战场景题

### 12.1 如何实现幂等插入（防重复）？

```sql
-- 方案1：唯一索引 + INSERT IGNORE（重复时静默跳过）
ALTER TABLE t ADD UNIQUE INDEX uniq_order_no (order_no);
INSERT IGNORE INTO t(order_no, amount) VALUES('20240101001', 100);

-- 方案2：ON DUPLICATE KEY UPDATE（重复时更新）
INSERT INTO t(order_no, amount, retry_count)
VALUES('20240101001', 100, 0)
ON DUPLICATE KEY UPDATE retry_count = retry_count + 1;

-- 方案3：REPLACE INTO（先 DELETE 再 INSERT，会改变主键，有风险，慎用）
REPLACE INTO t(order_no, amount) VALUES('20240101001', 100);
-- 注意：REPLACE 删除旧行时会同时删除该行关联的外键记录
```

### 12.2 如何查找第 N 高的薪资？

```sql
-- 方案1：子查询（通用）
SELECT DISTINCT salary
FROM employees
ORDER BY salary DESC
LIMIT N-1, 1;

-- 方案2：窗口函数（MySQL 8.0+，推荐，可处理 NULL）
SELECT salary
FROM (
  SELECT salary,
    DENSE_RANK() OVER (ORDER BY salary DESC) AS rk
  FROM employees
) t
WHERE rk = N;

-- 方案3：处理 N=1 时可能返回 NULL 的情况
SELECT IFNULL(
  (SELECT DISTINCT salary FROM employees ORDER BY salary DESC LIMIT N-1,1),
  NULL
) AS NthHighestSalary;
```

### 12.3 如何避免长事务？

```sql
-- 查看当前长事务（超过 60 秒）
SELECT trx_id, trx_started, trx_state, trx_mysql_thread_id,
       TIMESTAMPDIFF(SECOND, trx_started, NOW()) AS duration_sec,
       trx_query
FROM information_schema.INNODB_TRX
WHERE TIMESTAMPDIFF(SECOND, trx_started, NOW()) > 60
ORDER BY duration_sec DESC;

-- 杀死长事务（获取 thread_id 后 kill）
KILL QUERY {trx_mysql_thread_id};

-- 预防配置
SET SESSION innodb_lock_wait_timeout = 5;  -- 等锁超时时间（秒）
SET SESSION max_execution_time = 3000;     -- 查询最大执行时间（毫秒）
```

**业务层预防措施：**

- 事务中不做 RPC 调用、HTTP 请求等耗时操作
- 事务中不做交互式等待（等用户输入）
- 使用框架的事务注解时注意范围，避免把无需事务的查询包在事务中
- 定期 review 慢事务监控

### 12.4 update 语句执行流程

```
客户端发送: UPDATE users SET name='李四' WHERE id=1;

1. 连接器：建立/复用连接，验证权限
2. 查询缓存：8.0 已移除
3. 分析器：词法分析 → 语法分析 → 生成 AST
4. 优化器：选择执行计划（选哪个索引，JOIN 顺序等）
5. 执行器：
   a. 调用 InnoDB 接口，通过 Buffer Pool 找到 id=1 的数据页
   b. 若页不在内存，从磁盘读入 Buffer Pool
   c. 执行更新，修改 Buffer Pool 中的数据页（脏页）
   d. 写 undo log（记录旧值，用于回滚）
   e. 写 redo log（prepare 状态）
   f. 写 binlog
   g. 提交事务，redo log 变为 commit 状态
   h. 后台线程异步将脏页刷入磁盘（不是在提交时同步刷盘）
```

### 12.5 线上 CPU 飙高紧急排查

```bash
# 1. 找出 MySQL 中 CPU 高的线程
SHOW PROCESSLIST;
-- 或
SELECT * FROM information_schema.PROCESSLIST
WHERE COMMAND != 'Sleep'
ORDER BY TIME DESC LIMIT 20;

# 2. 找出运行时间长 / 有问题的 SQL
SELECT * FROM information_schema.PROCESSLIST
WHERE TIME > 10
ORDER BY TIME DESC;

# 3. EXPLAIN 分析问题 SQL

# 4. 检查是否有大量 Using filesort / Using temporary
# 5. 检查是否有锁等待
SELECT * FROM performance_schema.data_lock_waits;

# 6. 紧急情况 kill 问题 SQL
KILL QUERY {process_id};
```

---

## 附录：面试常问的对比题

### Q: CHAR vs VARCHAR 如何选择？

- CHAR(N)：定长，最大 255 字符，不足用空格填充；适合长度固定的字段（手机号、MD5、UUID）
- VARCHAR(N)：变长，最大 65535 字节（受行长度限制）；适合长度不定的字段
- 频繁更新的字段用 CHAR 更好（定长不会产生碎片）

### Q: DELETE vs TRUNCATE vs DROP？

| 操作 | 速度 | 回滚 | WHERE | 触发器 | DDL/DML |
|------|------|------|-------|--------|---------|
| DELETE | 慢（逐行） | ✅ 可回滚 | ✅ | ✅ 触发 | DML |
| TRUNCATE | 快（重建表） | ❌ 不可回滚 | ❌ | ❌ 不触发 | DDL |
| DROP | 最快（删表） | ❌ | — | ❌ | DDL |

### Q: IN 和 EXISTS 如何选择？

```sql
-- IN：先执行子查询，结果集小时效率高
SELECT * FROM orders WHERE user_id IN (SELECT id FROM vip_users);

-- EXISTS：外表驱动，子查询中发现一条即停止，外表小时效率高
SELECT * FROM orders o WHERE EXISTS (SELECT 1 FROM vip_users v WHERE v.id = o.user_id);

-- 口诀：外大内小用 IN，外小内大用 EXISTS
-- MySQL 8.0 优化器已能自动转换，实际差异减小
```

### Q: 为什么建议字段设置 NOT NULL？

1. NULL 值会使索引统计不准确，影响优化器判断
2. NULL 需要额外 1 bit 存储，NULL 值多时浪费空间
3. COUNT(列名) 不统计 NULL，容易产生 bug
4. 判断 NULL 需要用 IS NULL / IS NOT NULL，不能用 = / != ，容易写错
5. 复合索引中 NULL 值会让最左前缀失效（部分场景）

---

*文档生成时间：2026 年 4 月，适用 MySQL 5.7 / 8.0*
*重点章节：第二章（隔离级别）、第三章（MVCC）、第四章（锁）、第五章（慢 SQL）、第六章（主从）、第七章（分库分表）*
