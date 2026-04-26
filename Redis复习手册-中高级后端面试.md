# Redis 复习手册（中高级后端工程师面试版）

> 适用人群：5 年左右后端开发经验，面试中高级岗位
> 复习思路：基础原理 → 数据结构底层 → 持久化与高可用 → 实战问题 → 性能与运维 → 高频面试题
> 建议复习时长：3-5 天，每天 2-3 小时

---

## 目录

1. [Redis 基础概览](#一redis-基础概览)
2. [数据结构与底层实现](#二数据结构与底层实现)
3. [Redis 单线程模型与 IO 多路复用](#三redis-单线程模型与-io-多路复用)
4. [持久化机制（RDB / AOF）](#四持久化机制rdb--aof)
5. [过期策略与内存淘汰](#五过期策略与内存淘汰)
6. [高可用：主从、哨兵、集群](#六高可用主从哨兵集群)
7. [缓存三大经典问题](#七缓存三大经典问题穿透击穿雪崩)
8. [缓存与数据库一致性](#八缓存与数据库一致性)
9. [分布式锁](#九分布式锁)
10. [Redis 事务与 Lua 脚本](#十redis-事务与-lua-脚本)
11. [发布订阅 / Stream](#十一发布订阅--stream)
12. [性能优化与运维](#十二性能优化与运维)
13. [典型应用场景](#十三典型应用场景设计题)
14. [高频面试题 50 问](#十四高频面试题-50-问)

---

## 一、Redis 基础概览

### 1.1 Redis 是什么

Redis（Remote Dictionary Server）是一个开源的、基于内存的 Key-Value 存储系统，支持持久化、丰富的数据结构、发布订阅、Lua 脚本、事务、集群等特性。其特点：

- **内存存储**：读写性能极高，单机 QPS 可达 10W+
- **单线程模型**（核心命令处理）：避免并发竞争，简化设计
- **丰富的数据类型**：String、List、Hash、Set、ZSet、Bitmap、HyperLogLog、Geo、Stream
- **持久化**：支持 RDB 快照和 AOF 日志
- **高可用**：主从复制、哨兵、集群

### 1.2 为什么用 Redis

| 场景 | 用途 |
|------|------|
| 缓存 | 减轻 DB 压力，提升响应速度 |
| 计数器 | 浏览量、点赞数、限流 |
| 排行榜 | ZSet 天然支持 |
| 分布式锁 | SETNX / Redisson |
| 消息队列 | List / Stream / Pub-Sub |
| Session 共享 | 分布式系统统一存储 |
| 去重 | Set / HyperLogLog / Bitmap |
| 地理位置 | Geo |

### 1.3 Redis 为什么这么快

1. **基于内存**：内存读写比磁盘快几个数量级
2. **单线程避免上下文切换和锁竞争**
3. **IO 多路复用（epoll）**：单线程处理大量连接
4. **高效的数据结构**：SDS、跳表、压缩列表等针对性优化
5. **C 语言实现**，贴近系统底层

> 注意：Redis 6.0 起引入了多线程 IO（处理网络读写），但**命令执行依然是单线程**。

---

## 二、数据结构与底层实现

> 这是面试重灾区，必须掌握每种类型的底层实现及其切换条件。

### 2.1 String（字符串）

**应用**：缓存对象、计数器、分布式锁、限流

**底层实现**：SDS（Simple Dynamic String）

```c
struct sdshdr {
    int len;       // 字符串长度
    int free;      // 剩余可用空间
    char buf[];    // 字节数组
};
```

**SDS 相比 C 字符串的优势**：
1. O(1) 获取长度
2. 杜绝缓冲区溢出（自动扩容）
3. 减少修改字符串带来的内存重分配（**预分配**和**惰性空间释放**）
4. 二进制安全（可存图片、序列化对象）
5. 兼容部分 C 字符串函数

**编码方式**：
- `int`：保存整数值且能用 long 表示
- `embstr`：≤ 44 字节（Redis 3.2+），SDS 和 redisObject 连续分配
- `raw`：> 44 字节，SDS 和 redisObject 分别分配

**常用命令**：`SET / GET / INCR / DECR / INCRBY / SETNX / SETEX / MSET / MGET / APPEND`

### 2.2 List（列表）

**应用**：消息队列、最新消息列表、文章评论

**底层实现**：
- Redis 3.2 之前：`ziplist`（小数据） + `linkedlist`（大数据）
- Redis 3.2+：**quicklist**（ziplist 的双向链表）
- Redis 7.0+：**listpack** 替代 ziplist

**quicklist 优势**：兼顾内存紧凑（ziplist）和插入效率（链表）。

**常用命令**：`LPUSH / RPUSH / LPOP / RPOP / LRANGE / BLPOP / BRPOP / LLEN`

**面试提示**：
- 用 `LPUSH + BRPOP` 实现简单消息队列（不可靠，建议用 Stream）
- `LRANGE key 0 -1` 获取全部元素

### 2.3 Hash（哈希）

**应用**：存储对象（用户信息）、购物车

**底层实现**：
- 元素少且小：`ziplist`（Redis 7.0 后为 `listpack`）
- 否则：`hashtable`

**编码切换条件**（默认）：
- `hash-max-ziplist-entries` 512
- `hash-max-ziplist-value` 64 字节

**rehash 渐进式**：避免一次性 rehash 阻塞主线程。维护两张哈希表 ht[0] / ht[1]，逐步迁移。

**常用命令**：`HSET / HGET / HMSET / HMGET / HGETALL / HDEL / HINCRBY / HEXISTS / HLEN`

### 2.4 Set（集合）

**应用**：标签系统、共同好友、去重

**底层实现**：
- 元素都是整数且数量少：`intset`
- 否则：`hashtable`
- Redis 7.2+：引入 `listpack` 优化小集合

**常用命令**：`SADD / SREM / SMEMBERS / SISMEMBER / SINTER / SUNION / SDIFF / SCARD / SPOP / SRANDMEMBER`

**面试提示**：
- `SINTER` 求交集可用于"共同关注"
- 大集合 `SUNIONSTORE / SINTERSTORE` 注意性能

### 2.5 ZSet（有序集合）⭐重点

**应用**：排行榜、延时队列、范围查询

**底层实现**：
- 元素少：`ziplist` / `listpack`
- 否则：`skiplist + hashtable`
  - skiplist 支持范围查询、按 score 排序
  - hashtable 支持 O(1) 通过 member 查 score

**跳表（SkipList）核心思想**：
- 多级索引的有序链表，平均查找 O(log N)
- 实现简单（vs 红黑树），范围查询友好
- 每个节点的层数随机生成（默认概率 1/4）

**为什么用跳表而不用红黑树**：
1. 范围查询更简单（红黑树需要中序遍历）
2. 实现简单
3. 内存可控（通过参数调节）
4. 平均插入复杂度低

**常用命令**：`ZADD / ZRANGE / ZREVRANGE / ZRANGEBYSCORE / ZRANK / ZINCRBY / ZSCORE / ZREM / ZCARD`

**Redis 6.2+** 引入 `ZRANGE` 统一命令，可代替 ZRANGEBYSCORE 等。

### 2.6 Bitmap（位图）

**应用**：签到、用户在线状态、布隆过滤器底层

**底层**：String 类型的位操作

**命令**：`SETBIT / GETBIT / BITCOUNT / BITOP / BITPOS`

**示例**：用户签到
```
SETBIT user:sign:1001:202604 25 1   # 4月26日签到
BITCOUNT user:sign:1001:202604       # 当月签到天数
```

### 2.7 HyperLogLog

**应用**：UV 统计（基数估算）

**特点**：
- 12KB 内存，可统计 2^64 个基数
- 误差约 0.81%
- **不能存储具体元素**，只能估算数量

**命令**：`PFADD / PFCOUNT / PFMERGE`

### 2.8 Geo

**应用**：附近的人、外卖配送范围

**底层**：基于 ZSet（GeoHash 编码作为 score）

**命令**：`GEOADD / GEOPOS / GEODIST / GEORADIUS / GEOSEARCH（6.2+）`

### 2.9 Stream（消息流）

**Redis 5.0** 新增，专为消息队列设计，解决 List 和 Pub-Sub 的不足。

**特点**：
- 持久化、消息回溯
- 消费者组（类似 Kafka）
- 消息确认 ACK
- 支持阻塞读

**命令**：`XADD / XREAD / XGROUP / XREADGROUP / XACK / XPENDING`

### 2.10 数据结构选型速查表

| 需求 | 推荐结构 |
|------|----------|
| 简单 KV、计数 | String |
| 队列、栈 | List / Stream |
| 对象 | Hash |
| 去重、标签 | Set |
| 排行榜、延时队列 | ZSet |
| 状态标记、签到 | Bitmap |
| UV 估算 | HyperLogLog |
| 地理位置 | Geo |
| 可靠消息队列 | Stream |

---

## 三、Redis 单线程模型与 IO 多路复用

### 3.1 单线程的优势

1. 没有并发问题，无需加锁
2. 避免线程上下文切换开销
3. 实现简单，可维护性高

### 3.2 单线程的瓶颈

- CPU 单核能力上限
- 大 key 阻塞主线程
- 复杂命令（如 KEYS *、SMEMBERS 大集合）阻塞

### 3.3 IO 多路复用

Redis 使用 epoll（Linux）/ kqueue（BSD）/ select 实现单线程下的高并发：

```
              ┌───────────────┐
   client1 ──▶│               │
   client2 ──▶│  IO 多路复用   │──▶ 文件事件分派器 ──▶ 命令处理器（单线程）
   clientN ──▶│   (epoll)     │
              └───────────────┘
```

**事件类型**：
- 文件事件：客户端连接、读写
- 时间事件：定期任务（过期 key 清理、AOF 刷盘等）

### 3.4 Redis 6.0 多线程

**只在网络 IO 处理上引入多线程**，命令执行依然是单线程。

```
[网络读] -> [命令解析] -> [命令执行（主线程）] -> [响应写回]
   ↑多线程       ↑多线程            ↑单线程               ↑多线程
```

**开启方式**：
```conf
io-threads 4
io-threads-do-reads yes
```

> 注意：默认只对写做多线程，读需要显式开启。

---

## 四、持久化机制（RDB / AOF）

### 4.1 RDB（快照）

**原理**：将某一时刻的内存数据生成快照文件 `dump.rdb`。

**触发方式**：
- 手动：`SAVE`（阻塞）/ `BGSAVE`（fork 子进程，不阻塞）
- 自动：`save 900 1`（900 秒内 1 次修改则触发）
- 主从同步：从节点复制时

**fork 的 Copy-On-Write**：
- 父进程继续处理请求
- 子进程持有父进程内存的"快照视图"
- 修改时复制对应内存页

**优点**：
- 文件紧凑、恢复快
- 适合做备份和灾难恢复
- fork 子进程，对主进程影响小

**缺点**：
- 数据丢失风险（最近一次快照之后的数据丢失）
- fork 子进程在数据量大时耗时较长

### 4.2 AOF（追加日志）

**原理**：记录所有写命令到 `appendonly.aof` 文件，重启时回放。

**写入流程**：
```
命令执行 → 写入 AOF 缓冲区 → fsync 刷盘 → 写入 AOF 文件
```

**刷盘策略**（appendfsync）：
| 策略 | 说明 | 性能 | 安全性 |
|------|------|------|--------|
| always | 每条命令同步刷盘 | 最低 | 最高（最多丢 1 条） |
| everysec | 每秒刷盘（默认） | 中 | 较高（最多丢 1 秒） |
| no | 由操作系统决定 | 最高 | 最低 |

**AOF 重写**：
- 触发：手动 `BGREWRITEAOF`，或自动（`auto-aof-rewrite-percentage`）
- 通过当前内存状态生成最小命令集
- 期间新命令写入"重写缓冲区"，重写完成后追加

**优点**：
- 数据丢失少，安全性高
- 文件可读

**缺点**：
- 文件体积大
- 恢复速度慢

### 4.3 混合持久化（Redis 4.0+）⭐推荐

**开启**：`aof-use-rdb-preamble yes`

**原理**：AOF 重写时，前半部分用 RDB 格式（紧凑），后半部分用 AOF 格式（增量命令）。

**优势**：兼顾 RDB 的快速恢复和 AOF 的低数据丢失。

### 4.4 选型建议

| 场景 | 建议 |
|------|------|
| 数据可丢失，性能优先 | RDB |
| 数据安全优先 | AOF（everysec） |
| 生产环境 | **混合持久化** |
| 缓存场景（不需要持久化） | 关闭持久化 |

---

## 五、过期策略与内存淘汰

### 5.1 过期 Key 删除策略

**三种策略**（Redis 实际使用 **2 + 3**）：

1. **定时删除**：到期立刻删除。CPU 不友好。
2. **惰性删除**：访问 key 时检查过期，过期则删除。CPU 友好但内存不友好。
3. **定期删除**：每隔一段时间扫描部分 key 删除过期的。折中方案。

**Redis 实际策略**：惰性删除 + 定期删除

**定期删除细节**：
- 默认每秒 10 次（`hz` 配置）
- 每次随机抽 20 个 key，过期则删除
- 如果过期比例 > 25%，继续抽（最多执行 25ms）

### 5.2 内存淘汰策略（maxmemory-policy）

当内存达到 `maxmemory` 时触发淘汰。

| 策略 | 说明 |
|------|------|
| `noeviction` | 不淘汰，写入报错（默认） |
| `allkeys-lru` | 所有 key，LRU 淘汰 |
| `allkeys-lfu` | 所有 key，LFU 淘汰（4.0+） |
| `allkeys-random` | 所有 key，随机淘汰 |
| `volatile-lru` | 仅设置过期时间的 key，LRU 淘汰 |
| `volatile-lfu` | 仅过期 key，LFU 淘汰 |
| `volatile-random` | 仅过期 key，随机淘汰 |
| `volatile-ttl` | 仅过期 key，TTL 越小越先淘汰 |

**LRU vs LFU**：
- **LRU**（最近最少使用）：基于访问时间，可能误杀新加入但访问频繁的 key
- **LFU**（最少使用频率）：基于访问频率，更适合热点数据

**Redis 的 LRU 是近似 LRU**：通过随机采样实现，不是严格 LRU（节省内存）。

### 5.3 选型建议

- 缓存场景，热点数据明显 → `allkeys-lfu`
- 缓存场景，无明显热点 → `allkeys-lru`
- 部分数据持久化（不希望被淘汰） → `volatile-lru` / `volatile-lfu`
- 生产强烈不建议 `noeviction`（会导致写失败）

---

## 六、高可用：主从、哨兵、集群

### 6.1 主从复制（Replication）

**作用**：读写分离、数据备份、故障转移基础

**复制流程**：

#### 全量同步（首次或断线过久）
1. 从节点发送 `PSYNC ? -1`
2. 主节点 `BGSAVE` 生成 RDB，期间命令写入复制缓冲区
3. 主节点发送 RDB 给从节点
4. 从节点加载 RDB
5. 主节点发送复制缓冲区中累积的命令

#### 增量同步（断线重连）
- 基于**复制偏移量 offset** + **复制积压缓冲区 repl_backlog** + **runid**
- 从节点发送 `PSYNC <runid> <offset>`
- 如果 offset 还在缓冲区内，发送增量；否则全量

**关键概念**：
- `runid`：主节点唯一标识
- `repl_backlog_buffer`：环形缓冲区，所有从共享，默认 1MB
- `master_repl_offset`：主节点的复制偏移量

**主从复制是异步的**，可能数据丢失。

### 6.2 哨兵（Sentinel）

**作用**：监控主从、自动故障转移、配置中心

**核心功能**：
1. **监控**：定期 PING 主从节点
2. **通知**：故障时通知客户端
3. **自动故障转移**：主节点宕机时选举新主
4. **配置提供**：客户端通过哨兵发现主节点

**故障判定**：
- **主观下线（SDOWN）**：单个哨兵认为节点不可用
- **客观下线（ODOWN）**：达到 quorum 数量哨兵确认下线

**故障转移流程**：
1. 哨兵选举 leader（基于 Raft 算法）
2. Leader 选出新主节点（优先级、复制偏移量、runid）
3. 通知其他从节点 SLAVEOF 新主
4. 通知客户端

**新主选举规则**：
1. 排除已下线、断线过久的从节点
2. 比较 `slave-priority`（小者优先）
3. 比较复制偏移量（大者优先）
4. 比较 runid（小者优先）

**部署建议**：哨兵节点至少 3 个，避免脑裂。

### 6.3 Cluster（集群）⭐重点

**作用**：数据分片、水平扩展、高可用

**核心概念**：
- **16384 个哈希槽**（slot）
- 数据分片：`slot = CRC16(key) % 16384`
- 每个主节点负责一部分槽
- 主从结构：每个分片 1 主多从

**为什么是 16384 个槽（不是 65536）**：
1. 心跳包大小：16384/8 = 2KB，65536/8 = 8KB，节省带宽
2. 集群规模通常 < 1000 节点，16384 已足够分散

**客户端路由**：
- **MOVED 重定向**：永久转移
- **ASK 重定向**：迁移过程中临时转移
- 推荐用智能客户端（缓存槽映射）

**hash tag**：用 `{}` 强制相同槽
```
SET user:{1001}:name Tom
SET user:{1001}:age  20
# 两个 key 都会落到同一个 slot
```

**集群限制**：
1. 不支持多 key 操作（除非在同一槽）
2. 不支持多数据库（只能用 db 0）
3. 复制只支持一层（不能从节点的从节点）

**选举流程**：
- 从节点检测主下线
- 等待延迟（基于复制偏移量）
- 向其他主节点拉票
- 获得超过半数主节点同意，升级为主

**脑裂问题与防护**：
```conf
min-replicas-to-write 1
min-replicas-max-lag 10
```
表示：主节点至少有 1 个从节点的延迟 ≤ 10s 才接受写入。

### 6.4 三种方案对比

| 方案 | 数据分片 | 高可用 | 适用场景 |
|------|----------|--------|----------|
| 主从 | 否 | 否（手动切换） | 读多写少，小规模 |
| 哨兵 | 否 | 是 | 中小规模，单机内存够用 |
| Cluster | 是 | 是 | 大规模，海量数据 |

---

## 七、缓存三大经典问题（穿透、击穿、雪崩）

### 7.1 缓存穿透

**定义**：查询**不存在的数据**，缓存和 DB 都没有，每次请求都打到 DB。

**典型场景**：恶意攻击、爬虫扫描不存在的 ID。

**解决方案**：
1. **缓存空对象**：DB 查不到也缓存（设置较短 TTL，如 5 分钟）
   ```java
   if (data == null) {
       redis.setex(key, 300, "NULL_PLACEHOLDER");
   }
   ```
2. **布隆过滤器**：在缓存前加一层布隆过滤器，过滤不存在的 key
   - 优点：内存占用小
   - 缺点：有一定误判率，删除困难（需用 Counting Bloom Filter）
3. **接口限流、参数校验**：拦截明显非法请求

### 7.2 缓存击穿

**定义**：**某个热点 key 过期**瞬间，大量请求同时打到 DB。

**解决方案**：
1. **互斥锁（推荐）**：只允许一个线程查 DB 并回写缓存
   ```java
   String value = redis.get(key);
   if (value == null) {
       if (redis.setnx(lockKey, "1", 10)) {  // 加锁
           try {
               value = db.query();
               redis.setex(key, 3600, value);
           } finally {
               redis.del(lockKey);
           }
       } else {
           Thread.sleep(50);
           return get(key);  // 重试
       }
   }
   ```
2. **逻辑过期**：value 中存逻辑过期时间，过期后异步刷新
3. **永不过期 + 后台定时更新**

### 7.3 缓存雪崩

**定义**：**大量 key 同时过期**，或 Redis 宕机，请求全部打到 DB。

**解决方案**：
1. **过期时间加随机值**：`expire = base + random(0, 300)`
2. **多级缓存**：本地缓存（Caffeine）+ Redis
3. **限流降级**：Sentinel / Hystrix
4. **Redis 高可用**：哨兵 / 集群
5. **预热**：提前加载热点数据
6. **熔断**：DB 压力过大时直接返回默认值

### 7.4 三者对比

| 问题 | 原因 | 核心方案 |
|------|------|----------|
| 穿透 | 数据不存在 | 布隆过滤器、空对象 |
| 击穿 | 单个热点 key 过期 | 互斥锁、逻辑过期 |
| 雪崩 | 大量 key 同时过期 / Redis 挂 | 随机 TTL、多级缓存、高可用 |

---

## 八、缓存与数据库一致性

### 8.1 四种更新策略

#### 1. 先更新 DB，再更新缓存 ❌
- 并发场景下可能 A 先更新 DB，B 后更新 DB 但 B 先更新缓存，导致缓存脏数据

#### 2. 先更新缓存，再更新 DB ❌
- DB 失败时缓存已脏

#### 3. 先删除缓存，再更新 DB ❌
- 删除缓存后，更新 DB 前，另一线程读到旧数据并回写缓存
- 解决：**延时双删**（更新 DB 后再 sleep + delete 一次）

#### 4. 先更新 DB，再删除缓存 ✅（**Cache Aside Pattern**）
- 业界主流方案
- 极端场景下仍可能不一致：A 读 DB（旧值）→ B 写 DB → B 删缓存 → A 写缓存（旧值）
  - 实际概率低（要求读比写慢）
  - 设置较短 TTL 兜底

### 8.2 强一致性方案

1. **延时双删**
   ```
   delete cache → update db → sleep(N ms) → delete cache
   ```
2. **基于 binlog 的异步删除**（Canal）
   ```
   DB binlog → Canal → MQ → 消费者删除缓存
   ```
   优点：业务代码无侵入，最终一致性
3. **分布式事务**（如 Seata）：复杂、性能差，慎用

### 8.3 最终方案推荐

```
读：Cache Aside（先读缓存，命中返回；不命中读 DB 回写缓存）
写：先更新 DB，再删除缓存 + 短 TTL 兜底 + 通过 Canal 监听 binlog 异步删缓存
```

---

## 九、分布式锁

### 9.1 实现方式

#### 方案 1：SETNX + EXPIRE（错误示范）
```
SETNX lock 1
EXPIRE lock 10
```
**问题**：两条命令非原子，宕机可能死锁。

#### 方案 2：SET NX EX（正确）
```
SET lock value NX EX 10
```
原子操作，但仍有问题：
- **释放别人的锁**：A 拿到锁，业务执行超时，锁过期，B 拿到锁，A 执行完释放了 B 的锁

#### 方案 3：SET NX EX + 唯一 value（uuid）+ Lua 释放
```lua
-- 加锁
SET lock <uuid> NX EX 10

-- 释放（Lua 保证原子）
if redis.call("get", KEYS[1]) == ARGV[1] then
    return redis.call("del", KEYS[1])
else
    return 0
end
```

#### 方案 4：Redisson（生产推荐）⭐
- 自动续期（**看门狗机制**，默认 30s 锁，每 10s 续期）
- 可重入
- 可中断、超时获取
- 支持读写锁、信号量、闭锁

**Redisson 看门狗源码思路**：
```
加锁成功 → 启动定时任务（10s 一次）→ 锁还在则续期到 30s → 业务结束手动 unlock 取消任务
```

### 9.2 RedLock（红锁）

**场景**：Redis 主从架构下，主宕机时锁可能丢失（异步复制）。

**RedLock 思路**（Redis 作者提出）：
1. 依次向 N 个独立 Redis 节点（无主从）申请锁
2. 超过 N/2 + 1 节点成功才算获取成功
3. 总耗时小于锁有效期

**争议**：
- 分布式系统专家 Martin Kleppmann 质疑（时钟漂移、GC 暂停）
- 实际生产很少用，因为复杂度高

**实践建议**：业务能容忍极端故障下的短时不一致，用普通 Redis 锁即可；强一致用 ZooKeeper / etcd。

### 9.3 锁的关键考量

| 维度 | 关注点 |
|------|--------|
| 互斥性 | 同一时刻只有一个客户端持有 |
| 防死锁 | 超时自动释放 |
| 防误删 | 唯一标识 + Lua 原子释放 |
| 可重入 | 同一线程可重复加锁 |
| 自动续期 | 业务超时不丢锁（Redisson 看门狗） |
| 高可用 | 主从、集群、RedLock |

---

## 十、Redis 事务与 Lua 脚本

### 10.1 Redis 事务（MULTI / EXEC）

**特点**：
- `MULTI` 开启事务
- 命令进入队列，不立即执行
- `EXEC` 执行，`DISCARD` 取消
- **不保证原子性**（执行期间某条失败，其他仍执行）
- **不支持回滚**

**WATCH 实现乐观锁**：
```
WATCH balance
val = GET balance
MULTI
SET balance (val - 10)
EXEC   -- balance 在 WATCH 后被修改，则失败返回 nil
```

> 由于事务限制，生产中更常用 Lua 脚本。

### 10.2 Lua 脚本

**优势**：
- **原子性**：整个脚本作为一个命令执行
- **减少网络往返**
- **复用**：脚本可缓存（`SCRIPT LOAD` + `EVALSHA`）

**示例**：限流（令牌桶）
```lua
local key = KEYS[1]
local capacity = tonumber(ARGV[1])
local tokens = tonumber(redis.call('get', key) or capacity)
if tokens > 0 then
    redis.call('decr', key)
    return 1
else
    return 0
end
```

**注意事项**：
- Lua 脚本会**阻塞主线程**，不要写慢逻辑
- 不要在脚本中调用阻塞命令（BLPOP 等）

---

## 十一、发布订阅 / Stream

### 11.1 Pub/Sub

```
SUBSCRIBE channel
PUBLISH channel message
```

**问题**：
- 消息不持久化（订阅者离线就丢）
- 没有 ACK
- 不支持消费者组

**适用场景**：实时通知（如缓存失效广播），不适合可靠消息队列。

### 11.2 Stream（5.0+）⭐

**Stream vs Pub/Sub vs List**：

| 能力 | List | Pub/Sub | Stream |
|------|------|---------|--------|
| 持久化 | ✅ | ❌ | ✅ |
| 消费者组 | ❌ | ❌ | ✅ |
| 消息回溯 | ❌ | ❌ | ✅ |
| ACK | ❌ | ❌ | ✅ |

**核心命令**：
```
XADD mystream * field1 value1     # 添加消息
XREAD COUNT 10 STREAMS mystream 0 # 读取
XGROUP CREATE mystream g1 $       # 创建消费者组
XREADGROUP GROUP g1 c1 COUNT 10 STREAMS mystream >
XACK mystream g1 <id>             # 确认
XPENDING mystream g1              # 查看未确认
```

**与 Kafka 对比**：Stream 功能类似但生态、吞吐量不如 Kafka。轻量场景可用 Stream，重场景用 Kafka / RocketMQ。

---

## 十二、性能优化与运维

### 12.1 大 Key 问题

**定义**：单个 key 过大（如 String > 10KB，集合元素 > 5000）

**危害**：
- 阻塞主线程（删除、序列化）
- 网络流量集中
- 集群迁移困难

**排查**：
```
redis-cli --bigkeys
MEMORY USAGE <key>
```

**解决**：
- 拆分（Hash 分片，按业务维度）
- 用 `UNLINK`（异步删除）替代 `DEL`
- 集合用 `SSCAN / HSCAN` 替代 `SMEMBERS / HGETALL`

### 12.2 热 Key 问题

**定义**：某个 key 访问 QPS 远高于其他

**危害**：单节点压力大，集群中分片不均

**排查**：
- `redis-cli --hotkeys`（需开启 LFU）
- 监控 `MONITOR`（生产慎用）
- 客户端埋点统计

**解决**：
- 多级缓存（本地 + Redis）
- 热 key 拆分（key_1, key_2, ..., key_n，随机访问）
- 读写分离

### 12.3 慢查询

```
config set slowlog-log-slower-than 10000  # 10ms
slowlog get 100
slowlog reset
```

**常见慢命令**：`KEYS *`、`SMEMBERS`、`HGETALL`（大集合）、复杂的 `ZRANGEBYLEX`

**生产禁用**：`KEYS *`，用 `SCAN` 替代。

### 12.4 内存优化

1. **合理设置 maxmemory** + 淘汰策略
2. **使用合适的数据结构**（小数据用 ziplist/listpack）
3. **压缩**：开启 `list-compress-depth`
4. **客户端缓存**（Redis 6 Tracking）
5. **关闭不必要的持久化**（缓存场景）
6. **冷数据迁移**到磁盘存储（如 SSDB）

### 12.5 客户端连接

- 使用**连接池**（Jedis Pool / Lettuce）
- 合理设置超时（连接超时、读超时）
- 开启 **Pipeline**（批量命令）减少 RTT
- Redis 6 支持 **Client Tracking**（客户端缓存）

### 12.6 Pipeline vs 事务 vs Lua

| 特性 | Pipeline | MULTI/EXEC | Lua |
|------|----------|------------|-----|
| 原子性 | ❌ | 部分 | ✅ |
| 减少 RTT | ✅ | ✅ | ✅ |
| 服务端逻辑 | ❌ | ❌ | ✅ |

### 12.7 监控指标

| 指标 | 含义 |
|------|------|
| `used_memory` | 已用内存 |
| `mem_fragmentation_ratio` | 内存碎片率（>1.5 需关注） |
| `instantaneous_ops_per_sec` | QPS |
| `keyspace_hits / misses` | 命中率 |
| `connected_clients` | 客户端数 |
| `evicted_keys` | 淘汰 key 数 |
| `expired_keys` | 过期 key 数 |
| `master_link_status` | 主从同步状态 |

---

## 十三、典型应用场景设计题

### 13.1 排行榜

```
ZADD rank:202604 100 user1
ZADD rank:202604 200 user2
ZINCRBY rank:202604 10 user1   # 加分
ZREVRANGE rank:202604 0 9 WITHSCORES   # Top 10
ZRANK rank:202604 user1   # 用户排名
```

### 13.2 限流

#### 1. 计数器（固定窗口）
```
INCR counter:user:1001:202604261200
EXPIRE counter:user:1001:202604261200 60
# > 阈值则限流
```

#### 2. 滑动窗口（ZSet）
```lua
local key = KEYS[1]
local now = tonumber(ARGV[1])
local window = tonumber(ARGV[2])
local limit = tonumber(ARGV[3])

redis.call('ZREMRANGEBYSCORE', key, 0, now - window)
local count = redis.call('ZCARD', key)
if count < limit then
    redis.call('ZADD', key, now, now)
    redis.call('EXPIRE', key, window / 1000)
    return 1
else
    return 0
end
```

#### 3. 令牌桶（Lua + INCR）
（见 10.2 示例）

### 13.3 分布式 ID

```
INCR order:id:202604   # 简单递增
# 或者结合时间戳：date + 自增
```

### 13.4 延时队列

#### 方案 1：ZSet（score 为执行时间戳）
```
ZADD delay_queue 1714200000 task_data
# 消费者轮询：ZRANGEBYSCORE delay_queue 0 now
```

#### 方案 2：Redisson 的 RDelayedQueue
基于 ZSet + List 实现，更可靠。

#### 方案 3：Stream

### 13.5 秒杀

```lua
-- 库存原子扣减
local stock = redis.call('GET', KEYS[1])
if tonumber(stock) > 0 then
    redis.call('DECR', KEYS[1])
    return 1
else
    return 0
end
```

**完整方案**：
1. 提前预热库存到 Redis
2. Lua 脚本扣减库存
3. 扣减成功的请求发 MQ
4. 消费者落库
5. 缓存与 DB 异步对账

### 13.6 签到系统

```
SETBIT sign:user:1001:202604 25 1   # 第26天签到（位从0开始）
BITCOUNT sign:user:1001:202604       # 当月签到天数
BITPOS sign:user:1001:202604 0       # 第一个未签到日
```

### 13.7 用户去重 / UV 统计

- 精确：Set / Bitmap
- 近似（亿级）：HyperLogLog

### 13.8 附近的人

```
GEOADD geo:users 116.404 39.915 "user1"
GEOSEARCH geo:users FROMLONLAT 116.404 39.915 BYRADIUS 1 km ASC
```

---

## 十四、高频面试题 50 问

> 答案要点列于每题后，建议自己先答再对照。

### 基础类

**1. Redis 为什么快？**
内存 + 单线程（无锁竞争）+ epoll IO 多路复用 + 高效数据结构 + C 实现。

**2. Redis 6 多线程改了什么？**
只把网络 IO 处理变成多线程（解析、读写），命令执行仍单线程。

**3. Redis 与 Memcached 区别？**
Redis 数据类型丰富、持久化、主从复制、集群、Lua、事务、发布订阅；Memcached 只支持简单 KV，纯内存。

**4. String 底层为什么用 SDS？**
O(1) 取长度、防溢出、二进制安全、减少内存分配次数。

**5. ZSet 底层为什么用跳表？**
范围查询友好、实现简单、内存可调、平均 O(log N)。

### 数据结构类

**6. Hash 何时从 ziplist 转 hashtable？**
元素数量 > 512 或 value > 64 字节（默认）。

**7. List 为什么用 quicklist？**
ziplist 节省内存但插入差，linkedlist 插入快但内存大；quicklist 是 ziplist 的双向链表，折中。

**8. Set 用什么实现？**
全整数小集合用 intset，否则用 hashtable（7.2+ 小集合用 listpack）。

**9. ZSet 中 hashtable 和 skiplist 各自作用？**
hashtable 用 member 查 score（O(1)），skiplist 范围查询和排序（O(log N)）。

**10. Bitmap 与 BitField 区别？**
Bitmap 操作单比特；BitField 可一次操作多个位段，支持有符号整数。

### 持久化类

**11. RDB 和 AOF 区别？**
见第四章。

**12. AOF 重写做了什么？**
基于当前内存状态生成最小命令集。期间新命令写入重写缓冲区。

**13. fork 会阻塞吗？**
fork 系统调用本身会短暂阻塞主线程（复制页表），数据量大时可能几十毫秒。

**14. 混合持久化怎么工作？**
AOF 重写时，前半 RDB 格式 + 后半增量 AOF。重启先加载 RDB，再回放 AOF。

**15. AOF 刷盘策略选哪个？**
生产推荐 everysec，最多丢 1 秒数据。

### 过期与淘汰类

**16. Redis 怎么删除过期 key？**
惰性删除 + 定期删除。

**17. 内存满了怎么办？**
触发 maxmemory-policy 淘汰策略。

**18. LRU 和 LFU 区别？**
LRU 看最近访问时间，LFU 看访问频率。LFU 更适合热点数据。

**19. Redis LRU 是真 LRU 吗？**
不是。是基于随机采样的近似 LRU（采样数由 maxmemory-samples 控制）。

### 高可用类

**20. 主从复制流程？**
PSYNC → 全量（RDB + 复制缓冲区）/ 增量（offset + repl_backlog）。

**21. 主从断开重连，全量还是增量？**
看 offset 是否还在 repl_backlog 中，在则增量，不在则全量。

**22. 哨兵主观下线和客观下线？**
单个哨兵认为下线 = 主观；超过 quorum 数量哨兵认为下线 = 客观。

**23. 哨兵选主规则？**
排除不可用 → 比 priority → 比 offset → 比 runid。

**24. 集群为什么是 16384 个槽？**
心跳包大小（2KB） + 集群规模通常不大。

**25. 集群如何路由？**
CRC16(key) % 16384，客户端缓存槽映射，MOVED/ASK 重定向。

**26. 集群支持事务吗？**
支持单 key 事务和同槽多 key 事务（用 hash tag）。

**27. 脑裂问题怎么解决？**
配置 `min-replicas-to-write` 和 `min-replicas-max-lag`。

### 缓存问题类

**28. 缓存穿透怎么解决？**
布隆过滤器 + 缓存空对象 + 接口校验。

**29. 缓存击穿？**
互斥锁、逻辑过期、永不过期 + 后台刷新。

**30. 缓存雪崩？**
TTL 加随机、多级缓存、限流降级、Redis 高可用。

**31. 布隆过滤器原理？**
N 个哈希函数 + 位数组。可能误判（说有可能没有），不会漏判。

**32. 缓存与 DB 一致性？**
Cache Aside（先更新 DB，再删除缓存）+ 短 TTL + binlog 异步删除。

**33. 为什么是删除缓存而不是更新缓存？**
减少并发竞争，懒加载思想，避免无用计算。

**34. 双删策略？**
delete cache → update db → sleep → delete cache。兜底解决并发问题。

### 分布式锁类

**35. 怎么用 Redis 实现分布式锁？**
SET NX EX + 唯一 value + Lua 释放。

**36. 锁过期但业务没执行完怎么办？**
Redisson 看门狗自动续期。

**37. RedLock 是什么？**
向 N 个独立 Redis 节点申请锁，超过 N/2+1 成功才算获取。

**38. 主节点挂了，锁会丢吗？**
普通主从架构下可能丢（异步复制）。RedLock 一定程度上解决，但有争议。

### 事务与脚本类

**39. Redis 事务支持回滚吗？**
不支持。命令入队语法错误整体不执行；运行时错误其他命令仍执行。

**40. Lua 脚本是原子的吗？**
是。整个脚本作为一个命令执行，期间不会插入其他命令。

**41. WATCH 是乐观锁还是悲观锁？**
乐观锁（CAS）。

### 性能类

**42. 大 Key 怎么处理？**
拆分、UNLINK 异步删、SCAN 替代全量命令。

**43. 热 Key 怎么处理？**
本地缓存、key 拆分、读写分离。

**44. Pipeline 和 MULTI 区别？**
Pipeline 不保证原子；MULTI 保证按序执行（不保证原子语义）。

**45. KEYS 和 SCAN 区别？**
KEYS 一次性返回，阻塞；SCAN 游标分批返回，不阻塞。

### 实战类

**46. 用 Redis 实现限流？**
固定窗口（INCR）、滑动窗口（ZSet）、令牌桶（Lua）。

**47. 用 Redis 实现延时队列？**
ZSet（score 为执行时间），消费者轮询。

**48. 排行榜如何分页？**
ZREVRANGE key (page-1)*size page*size-1 WITHSCORES。

**49. 怎么统计日活 UV？**
精确：Set / Bitmap；近似：HyperLogLog。

**50. Session 共享方案？**
Redis Hash 存 Session，配合 Spring Session / Shiro。

---

## 十五、面试加分项

### 1. 能讲清楚源码细节
- SDS 结构、扩容策略
- 渐进式 rehash 流程
- 跳表的层数随机化
- AOF 重写 + 重写缓冲区

### 2. 能举生产案例
- 我们曾用 Redis Cluster + 本地缓存解决某热点商品的击穿问题
- 用 Lua 脚本实现秒杀库存扣减，QPS 从 5K 提升到 30K
- 通过 bigkeys 排查 + Hash 拆分解决某大 key 引起的主从同步阻塞

### 3. 能对比选型
- Redis vs Memcached vs Caffeine（多级缓存）
- Stream vs Kafka
- Redis 锁 vs ZooKeeper / etcd

### 4. 能识别坑点
- 缓存与 DB 一致性的极端场景
- RedLock 的争议
- Cluster 的多 key 限制
- 大 key、热 key、慢命令、网络抖动

---

## 十六、复习清单（建议打印）

- [ ] 五大基础数据类型 + 底层编码切换条件
- [ ] SDS / 跳表 / quicklist / 渐进式 rehash 原理
- [ ] 单线程 + IO 多路复用模型
- [ ] RDB / AOF / 混合持久化
- [ ] 过期策略 + 8 种淘汰策略
- [ ] 主从复制 PSYNC 流程
- [ ] 哨兵故障转移流程
- [ ] Cluster 16384 槽 + 路由
- [ ] 缓存穿透/击穿/雪崩
- [ ] Cache Aside + 延时双删
- [ ] 分布式锁 + Redisson 看门狗
- [ ] Lua 脚本原子性
- [ ] 大 Key / 热 Key 排查与解决
- [ ] 限流、排行榜、延时队列、秒杀实战

---

## 参考资料

- 官方文档：https://redis.io/docs/
- 《Redis 设计与实现》黄健宏
- 《Redis 深度历险》钱文品
- 极客时间《Redis 核心技术与实战》
- Redis 源码：https://github.com/redis/redis

---

> 文档整理日期：2026-04-26
> 适用版本：Redis 7.x（兼顾 6.x）
> 祝面试顺利 🚀
