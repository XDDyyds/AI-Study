# Kafka 面试知识点整理（中高级后端工程师）

> 整理日期：2026-04-26  
> 适用场景：3~8 年后端工程师求职面试复习

---

## 目录

1. [Kafka 基础概念](#1-kafka-基础概念)
2. [整体架构与核心组件](#2-整体架构与核心组件)
3. [Topic、Partition 与副本机制](#3-topicpartition-与副本机制)
4. [消息存储原理](#4-消息存储原理)
5. [生产者（Producer）](#5-生产者producer)
6. [消费者（Consumer）与消费者组](#6-消费者consumer与消费者组)
7. [Offset 管理](#7-offset-管理)
8. [高可用与容错机制](#8-高可用与容错机制)
9. [消息可靠性保障（消息不丢失）](#9-消息可靠性保障消息不丢失)
10. [消息顺序性](#10-消息顺序性)
11. [重复消费与幂等性](#11-重复消费与幂等性)
12. [事务消息](#12-事务消息)
13. [性能优化与调优](#13-性能优化与调优)
14. [Kafka 与其他 MQ 对比](#14-kafka-与其他-mq-对比)
15. [常见面试题精选](#15-常见面试题精选)

---

## 1. Kafka 基础概念

### 1.1 什么是 Kafka

Kafka 是由 LinkedIn 开源、Apache 基金会维护的**分布式流处理平台**，核心能力包括：

- **消息队列**：高吞吐、持久化的发布/订阅消息系统
- **流存储**：支持消息的持久化存储与回溯消费
- **流处理**：配合 Kafka Streams 进行实时数据处理

### 1.2 核心术语

| 术语 | 说明 |
|------|------|
| **Broker** | Kafka 服务器节点，负责存储和转发消息 |
| **Topic** | 消息的逻辑分类，生产者向 Topic 发送，消费者从 Topic 消费 |
| **Partition** | Topic 的物理分片，每个 Partition 是有序的消息队列 |
| **Replica** | Partition 的副本，分为 Leader 和 Follower |
| **Producer** | 向 Kafka Topic 发送消息的客户端 |
| **Consumer** | 从 Kafka Topic 消费消息的客户端 |
| **Consumer Group** | 消费者组，同一 Group 内的消费者共同消费一个 Topic |
| **Offset** | 消息在 Partition 中的唯一偏移量（递增整数） |
| **ZooKeeper / KRaft** | 早期用 ZooKeeper 做元数据管理，Kafka 2.8+ 支持 KRaft 模式（内置 Raft） |
| **ISR** | In-Sync Replicas，与 Leader 保持同步的副本集合 |
| **LEO** | Log End Offset，副本最新写入消息的下一个位移 |
| **HW（High Watermark）** | 消费者可见的最大 Offset，取所有 ISR 副本中最小的 LEO |

---

## 2. 整体架构与核心组件

```
Producer → [Broker Cluster] → Consumer Group
                ↓
          ZooKeeper / KRaft
```

### 2.1 Broker 集群

- 多个 Broker 组成集群，每个 Broker 负责部分 Partition 的 Leader
- 客户端通过任意 Broker 获取元数据（bootstrap.servers），再连接对应 Leader
- Broker 之间通过 Follower 副本同步实现高可用

### 2.2 Controller

- 集群中有且仅有一个 **Controller Broker**
- 负责：Partition Leader 选举、Broker 上下线感知、副本状态管理
- Controller 故障后，其他 Broker 通过 ZooKeeper 选举新 Controller（KRaft 模式下由 Raft 协议保证）

### 2.3 ZooKeeper 的角色（传统模式）

- 存储 Broker 注册信息、Topic 元数据、Consumer Offset（旧版）
- Kafka 3.x 后强烈推荐使用 **KRaft 模式**，彻底移除 ZooKeeper 依赖
- KRaft 优势：简化运维、降低故障点、提升扩展性（支持百万级 Partition）

---

## 3. Topic、Partition 与副本机制

### 3.1 Partition 的作用

- **并行性**：Topic 分为多个 Partition，不同消费者可并行消费不同 Partition
- **有序性**：单个 Partition 内消息严格有序；跨 Partition 无序
- **扩展性**：增加 Partition 数即可线性扩展吞吐量

### 3.2 Partition 数量如何选择

- 一般原则：Partition 数 ≥ 消费者组内消费者数
- 过多 Partition 的代价：增加文件句柄、Controller 压力、Leader 选举耗时
- 经验值：单 Broker 建议不超过 **4000个 Partition**，集群级别不超过 **200000个**

### 3.3 副本机制

```
Leader  ←→  Follower1  Follower2
  ↑
Producer 写入
Consumer 读取（默认）
```

- 所有读写操作默认只走 **Leader 副本**（Kafka 2.4+ 支持 Follower 读，用于降低跨 AZ 流量）
- **Follower** 定期从 Leader 拉取（pull）消息进行同步
- **ISR（In-Sync Replicas）**：同步进度落后超过 `replica.lag.time.max.ms` 的 Follower 会被踢出 ISR

### 3.4 副本分配策略

Kafka 默认采用 **Round-Robin + Rack-Aware** 分配策略，确保副本分布在不同 Broker（甚至不同机架），提升容灾能力。

---

## 4. 消息存储原理

### 4.1 日志存储结构

每个 Partition 对应磁盘上的一个目录，目录下包含多个 **Segment**：

```
/data/kafka/topic-partition-0/
  ├── 00000000000000000000.log      # 消息数据文件
  ├── 00000000000000000000.index    # 稀疏索引（offset → 文件物理位置）
  ├── 00000000000000000000.timeindex # 时间索引
  ├── 00000000000000012345.log
  └── ...
```

- 文件名 = 该 Segment 的**起始 Offset**（20位数字）
- 新消息顺序追加写入当前活跃 Segment（`.log` 文件）

### 4.2 消息格式（Record Batch）

Kafka 0.11+ 使用 Record Batch 格式：

```
RecordBatch:
  BaseOffset / LastOffsetDelta / FirstTimestamp
  Magic (版本) / CRC / Attributes (压缩/事务标志)
  Records:
    Length / Attributes / TimestampDelta / OffsetDelta
    Key / Value / Headers
```

### 4.3 索引机制

- **稀疏索引**：不对每条消息建索引，每写入 `index.interval.bytes`（默认4KB）才记录一条
- 查找消息时：二分查找 `.index` 找到最近的物理位置 → 顺序扫描 `.log` 定位精确消息
- **时间索引**（`.timeindex`）：支持按时间戳查找消息

### 4.4 日志清理策略

| 策略 | 说明 | 配置 |
|------|------|------|
| **delete**（默认） | 超过保留时长/大小的 Segment 直接删除 | `log.retention.hours`、`log.retention.bytes` |
| **compact** | 对相同 Key 只保留最新 Value（适合 changelog 场景） | `log.cleanup.policy=compact` |

### 4.5 零拷贝（Zero Copy）

Kafka 使用 **sendfile 系统调用**（Linux），将数据从磁盘直接发送到网卡，跳过用户空间拷贝，大幅提升吞吐：

```
普通读取: 磁盘 → 内核缓冲区 → 用户缓冲区 → Socket缓冲区 → 网卡 (4次拷贝)
零拷贝:   磁盘 → 内核缓冲区 → 网卡                           (2次拷贝)
```

### 4.6 Page Cache

Kafka 大量依赖操作系统的 **Page Cache**（文件系统缓存）而非 JVM 堆内存：
- 写入时先写 Page Cache，由 OS 异步刷盘（可通过 `flush.ms`/`flush.messages` 控制）
- 读取时若数据在 Page Cache 中，完全不需要磁盘 I/O
- 重启 Kafka 后 Page Cache 仍存在，恢复速度快

---

## 5. 生产者（Producer）

### 5.1 发送流程

```
send(msg)
    ↓
拦截器 (Interceptor)
    ↓
序列化 (Serializer)
    ↓
分区器 (Partitioner) → 决定发往哪个 Partition
    ↓
RecordAccumulator（消息缓冲区，按 Partition 分 Deque<ProducerBatch>）
    ↓
Sender 线程（批量发送）
    ↓
NetworkClient → Broker
```

### 5.2 关键配置

| 配置项 | 说明 | 推荐值 |
|--------|------|--------|
| `acks` | 消息确认机制（见下文） | 生产环境用 `all`(`-1`) |
| `retries` | 失败重试次数 | `Integer.MAX_VALUE` |
| `retry.backoff.ms` | 重试间隔 | 100ms |
| `batch.size` | 批次大小（字节） | 16384（16KB），可调大 |
| `linger.ms` | 等待更多消息的延迟 | 5~100ms（提高吞吐） |
| `buffer.memory` | 缓冲区总大小 | 32MB |
| `compression.type` | 压缩方式 | `snappy` 或 `lz4` |
| `max.in.flight.requests.per.connection` | 未确认请求数上限 | 开启幂等时必须 ≤ 5 |
| `enable.idempotence` | 开启幂等性 | `true`（推荐） |

### 5.3 acks 机制详解

| acks 值 | 含义 | 可靠性 | 性能 |
|---------|------|--------|------|
| `0` | 不等待 Broker 确认，发出即认为成功 | 最低，可能丢消息 | 最高 |
| `1` | 等待 Leader 写入确认 | 中等，Leader 故障可能丢消息 | 中等 |
| `-1`/`all` | 等待所有 ISR 副本写入确认 | 最高 | 最低 |

> ⚠️ `acks=all` + `min.insync.replicas=2` 才是真正的强可靠保证

### 5.4 分区策略

- **指定 Partition**：直接发到指定分区
- **指定 Key**：`hash(key) % numPartitions`，相同 Key 发到同一 Partition（保序）
- **不指定 Key**：
  - Kafka 2.4 之前：Round-Robin
  - Kafka 2.4+：**Sticky Partitioner**（黏性分区，同一批次尽量发同一分区，减少小批次，提高吞吐）

### 5.5 消息压缩

- 在 Producer 端压缩（`compression.type`），在 Consumer 端解压
- 支持：`gzip`、`snappy`、`lz4`、`zstd`
- 压缩是针对 RecordBatch 整体，批次越大压缩效果越好
- 推荐：`lz4`（压缩比和速度的最佳平衡），生产环境大消息量用 `zstd`

---

## 6. 消费者（Consumer）与消费者组

### 6.1 消费者组工作原理

```
Topic: 4 个 Partition (P0, P1, P2, P3)

Consumer Group A (3个消费者):
  C1 → P0, P1
  C2 → P2
  C3 → P3

Consumer Group B (1个消费者):
  C1 → P0, P1, P2, P3  (全量消费)
```

- 同一 Consumer Group 内，每个 Partition **只能被一个消费者**消费
- 不同 Consumer Group 之间**互相独立**，都能全量消费
- 消费者数 > Partition 数时，多余消费者**空闲**

### 6.2 再均衡（Rebalance）

**触发条件**：
- 消费者加入/退出 Consumer Group
- Topic 的 Partition 数变化
- 消费者心跳超时（`session.timeout.ms`，默认45s）

**Rebalance 过程**（以 JoinGroup 协议为例）：
1. 消费者向 **Group Coordinator**（某个 Broker）发送 JoinGroup 请求
2. Coordinator 选出一个消费者作为 **Leader Consumer**
3. Leader Consumer 执行分区分配算法，返回分配结果给 Coordinator
4. Coordinator 将结果通过 SyncGroup 响应下发给所有消费者
5. 消费者按新分配开始消费

> ⚠️ Rebalance 期间**所有消费者停止消费**（Stop The World），是性能瓶颈

**减少 Rebalance 的方法**：
- 调大 `session.timeout.ms` 和 `heartbeat.interval.ms`（比例约 1:3）
- 使用 **静态成员**（`group.instance.id`），消费者重启后短时间内不触发 Rebalance
- 调大 `max.poll.interval.ms`，避免因处理时间过长被踢出组

### 6.3 分区分配策略

| 策略 | 说明 | 适用场景 |
|------|------|---------|
| **RangeAssignor**（默认） | 按 Topic 维度顺序分配，可能不均匀 | Topic 数少 |
| **RoundRobinAssignor** | 所有 Partition 轮询分配，较均匀 | 通用 |
| **StickyAssignor** | Rebalance 时尽量保持原有分配，减少迁移 | 推荐，减少重平衡影响 |
| **CooperativeStickyAssignor** | 增量式 Rebalance，不需要全体停止 | Kafka 2.4+ 推荐 |

### 6.4 消费者关键配置

| 配置项 | 说明 | 建议 |
|--------|------|------|
| `group.id` | 消费者组 ID | 必填 |
| `auto.offset.reset` | 无 Offset 时从哪里开始消费 | `earliest`（从最早）/ `latest`（从最新）|
| `enable.auto.commit` | 是否自动提交 Offset | 生产环境建议 `false`，手动提交 |
| `auto.commit.interval.ms` | 自动提交间隔 | 5000ms |
| `max.poll.records` | 每次 poll 拉取的最大消息数 | 根据处理能力调整 |
| `max.poll.interval.ms` | 两次 poll 的最大间隔 | 处理时间上限，超时会触发 Rebalance |
| `fetch.min.bytes` | 每次 fetch 的最小数据量 | 调大可提高吞吐，增加延迟 |
| `fetch.max.wait.ms` | 等待足够数据的最大时间 | 默认500ms |

### 6.5 推拉模型

Kafka 采用 **Pull 模型**（消费者主动拉取）：
- 优点：消费者可自主控制消费速率，避免 Push 模式下的消费者过载
- 缺点：消息延迟稍高，需要轮询（通过 `fetch.max.wait.ms` 缓解）

---

## 7. Offset 管理

### 7.1 Offset 存储

- **旧版**（Kafka 0.9 前）：Offset 存储在 ZooKeeper 中，性能差
- **新版**（Kafka 0.9+）：Offset 存储在内部 Topic **`__consumer_offsets`** 中（50个 Partition）

### 7.2 提交方式

**自动提交**（`enable.auto.commit=true`）：
- 每隔 `auto.commit.interval.ms` 自动提交最新 poll 到的 Offset
- 问题：消费者宕机时可能导致**重复消费**（已处理但未提交）或**消息丢失**（已提交但未处理）

**手动提交**：

```java
// 同步提交（阻塞，可靠）
consumer.commitSync();

// 异步提交（非阻塞，高吞吐，但失败不重试）
consumer.commitAsync((offsets, exception) -> {
    if (exception != null) log.error("Commit failed", exception);
});

// 同步+异步组合（推荐）：正常用异步，关闭前用同步
try {
    while (running) {
        records = consumer.poll(Duration.ofMillis(100));
        process(records);
        consumer.commitAsync();
    }
} finally {
    consumer.commitSync(); // 确保最后一批提交成功
}
```

**精确提交（按 Partition）**：

```java
Map<TopicPartition, OffsetAndMetadata> offsets = new HashMap<>();
offsets.put(new TopicPartition(topic, partition), 
            new OffsetAndMetadata(offset + 1)); // 注意：提交 offset+1
consumer.commitSync(offsets);
```

### 7.3 消费位移重置

```bash
# 重置到最早
kafka-consumer-groups.sh --reset-offsets --to-earliest --group my-group --topic my-topic --execute

# 重置到指定时间
kafka-consumer-groups.sh --reset-offsets --to-datetime 2024-01-01T00:00:00.000 --group my-group --topic my-topic --execute
```

---

## 8. 高可用与容错机制

### 8.1 Leader 选举

触发场景：Leader 所在 Broker 宕机、人工触发 Leader 迁移

**选举过程**：
1. Controller 检测到 Leader 下线
2. 从 **ISR 列表**中选择第一个副本作为新 Leader
3. 更新元数据，通知其他 Broker 和客户端

**如果 ISR 为空**：
- `unclean.leader.election.enable=false`（默认）：等待 ISR 副本恢复，可能长时间不可用
- `unclean.leader.election.enable=true`：允许 OSR（非同步）副本成为 Leader，可用性高但**可能丢消息**

### 8.2 ISR 机制详解

```
Leader  LEO=100
ISR:
  Follower1  LEO=99   → 在 ISR 中（延迟 < replica.lag.time.max.ms）
  Follower2  LEO=95   → 落后太多，被踢出 ISR（进入 OSR）

HW = min(100, 99) = 99  （消费者只能消费到 offset 98）
```

- `replica.lag.time.max.ms`（默认30s）：Follower 超过此时间未向 Leader 发送 Fetch 请求则被踢出 ISR
- Follower 追上 Leader 后会自动重新加入 ISR

### 8.3 数据一致性（HW 机制）

- **HW（High Watermark）**：所有 ISR 副本都已写入的最大 Offset
- 消费者只能消费 HW 以下的消息，保证消费到的消息不会因 Leader 切换而丢失

**Epoch 机制（Leader Epoch）**：
- Kafka 0.11+ 引入，解决 HW 截断导致的数据不一致问题
- 每次 Leader 切换，Epoch +1，Follower 根据 Epoch 而非 HW 判断是否需要截断

---

## 9. 消息可靠性保障（消息不丢失）

### 9.1 三个层面的丢消息场景

**Producer 端**：
- `acks=0` 或 `acks=1` 时，Leader 宕机可能丢消息
- 解决：`acks=all`，`retries > 0`，`enable.idempotence=true`

**Broker 端**：
- 消息写入 Page Cache 后未刷盘，Broker 宕机
- 解决：副本机制（`replication.factor ≥ 3`）+ `min.insync.replicas=2`
- 完全同步刷盘（`log.flush.interval.messages=1`）性能极差，不推荐，依赖副本更合适

**Consumer 端**：
- 先提交 Offset 再处理，处理失败消息丢失
- 解决：先处理后提交 Offset（手动提交）

### 9.2 最佳实践配置

```properties
# Producer
acks=all
retries=Integer.MAX_VALUE
enable.idempotence=true
max.in.flight.requests.per.connection=5

# Broker（Topic 级别）
replication.factor=3
min.insync.replicas=2
unclean.leader.election.enable=false

# Consumer
enable.auto.commit=false
# 手动在业务处理完成后 commitSync/commitAsync
```

---

## 10. 消息顺序性

### 10.1 Kafka 的顺序保证

- **Partition 内有序**：同一 Partition 内消息严格按写入顺序排列
- **跨 Partition 无序**：不同 Partition 之间无法保证顺序

### 10.2 如何保证全局有序

- 将 Topic 设置为**1个 Partition**（放弃并行性，仅适合低吞吐场景）
- 或通过业务逻辑保证同类消息使用**相同 Key**，路由到同一 Partition

### 10.3 Producer 端顺序问题

开启重试时，`max.in.flight.requests.per.connection > 1` 可能导致乱序：

```
发送 msg1，msg2
msg1 失败重试，msg2 先到达
→ Broker 收到顺序：msg2, msg1 ← 乱序！
```

**解决**：开启 `enable.idempotence=true`（会自动限制 `max.in.flight=5` 并使用序列号保序）

---

## 11. 重复消费与幂等性

### 11.1 重复消费的原因

- Consumer 处理消息后，提交 Offset 前宕机 → 重启后重复消费
- Rebalance 期间部分消息被不同消费者消费
- Producer 重试导致 Broker 端消息重复写入（幂等性解决）

### 11.2 Producer 幂等性（Exactly Once 写入）

```
enable.idempotence=true
```

原理：
- Producer 启动时分配 **PID（Producer ID）**
- 每条消息携带 `<PID, Partition, SequenceNumber>`
- Broker 检测到相同序列号则丢弃（去重），保证单会话内单 Partition 精确一次写入

限制：
- 仅保证**单 Producer 会话内、单 Partition**的幂等
- Producer 重启后 PID 改变，幂等性失效（需用事务解决）

### 11.3 Consumer 端幂等处理

Kafka 本身不提供消费端幂等，需业务层实现：

- **数据库唯一键**：消息 ID 作为唯一键，重复插入报错后忽略
- **Redis 去重**：`SET msg_id "1" NX EX 86400`，成功才处理
- **乐观锁**：基于版本号更新，重复消息版本号不匹配自动忽略
- **状态机**：消息处理前检查业务状态，幂等推进

---

## 12. 事务消息

### 12.1 Kafka 事务的用途

跨多个 Partition 的**原子写入**，常用于 Kafka Streams 的 Exactly-Once 语义（EOS）：
- 消费消息 + 处理 + 生产新消息，作为原子操作（Read-Process-Write）

### 12.2 使用方式

```java
// 配置事务 ID
props.put("transactional.id", "my-transactional-id");
props.put("enable.idempotence", "true");

producer.initTransactions();

try {
    producer.beginTransaction();
    
    producer.send(new ProducerRecord<>(outputTopic, key, value));
    
    // 如果同时需要提交消费 Offset（实现 EOS）
    producer.sendOffsetsToTransaction(offsets, consumerGroupMetadata);
    
    producer.commitTransaction();
} catch (Exception e) {
    producer.abortTransaction();
}
```

### 12.3 事务原理

- **Transaction Coordinator**：管理事务状态的特殊 Broker 角色
- 事务状态存储在内部 Topic `__transaction_state`
- 消费端需设置 `isolation.level=read_committed` 才能过滤未提交的事务消息（默认 `read_uncommitted`）

### 12.4 事务 vs 幂等性

| | 幂等性 | 事务 |
|--|--------|------|
| 作用范围 | 单 Partition | 跨 Partition、跨 Topic |
| 性能影响 | 小 | 较大（两阶段提交）|
| 适用场景 | 一般可靠性要求 | EOS、流处理 |

---

## 13. 性能优化与调优

### 13.1 吞吐量优化

**Producer 端**：
- 增大 `batch.size`（如 64KB~256KB）
- 增大 `linger.ms`（5~100ms）
- 开启压缩 `compression.type=lz4`
- 增加 Producer 并发数

**Consumer 端**：
- 增加 Consumer 数量（≤ Partition 数）
- 增大 `fetch.min.bytes`、`fetch.max.wait.ms`
- 增大 `max.poll.records`，配合多线程并行处理
- 消息处理异步化，避免 `max.poll.interval.ms` 超时

**Broker 端**：
- 增加 Partition 数量（提高并行度）
- 确保数据目录在高速 SSD
- 分离日志目录到不同磁盘（`log.dirs` 配置多个路径）
- 调整 JVM 堆大小（推荐 6~8GB，过大 GC 时间长）

### 13.2 延迟优化

- Producer：`linger.ms=0`，`batch.size` 调小
- Consumer：`fetch.min.bytes=1`，`fetch.max.wait.ms=0`
- Broker：`num.replica.fetchers` 增大，加快副本同步

### 13.3 磁盘与网络

```properties
# 增加网络线程数（处理客户端请求）
num.network.threads=8

# 增加 I/O 线程数（读写磁盘）
num.io.threads=16

# 请求队列大小
queued.max.requests=1000

# 每个 Socket 的发送/接收缓冲区
socket.send.buffer.bytes=1048576
socket.receive.buffer.bytes=1048576
```

### 13.4 监控指标（重要面试点）

| 指标 | 含义 | 关注阈值 |
|------|------|---------|
| `UnderReplicatedPartitions` | ISR 不足的分区数 | 必须为 0 |
| `OfflinePartitionsCount` | 无 Leader 的分区数 | 必须为 0 |
| `ActiveControllerCount` | 活跃 Controller 数 | 必须为 1 |
| `RequestHandlerAvgIdlePercent` | 请求处理线程空闲率 | < 30% 说明过载 |
| `NetworkProcessorAvgIdlePercent` | 网络线程空闲率 | < 30% 需扩容 |
| Consumer `Lag` | 消费者消费滞后量 | 持续增长需排查 |
| `BytesInPerSec` / `BytesOutPerSec` | 流入/流出流量 | 接近网络带宽需扩容 |

---

## 14. Kafka 与其他 MQ 对比

| 维度 | Kafka | RabbitMQ | RocketMQ | ActiveMQ |
|------|-------|----------|----------|---------|
| **吞吐量** | 极高（百万 TPS） | 中等（万级 TPS） | 高（十万级 TPS） | 中低 |
| **延迟** | 毫秒级 | 微秒级 | 毫秒级 | 毫秒级 |
| **消息顺序** | Partition 内有序 | 队列内有序 | 全局/分区有序 | 队列内有序 |
| **消息回溯** | ✅ 支持（按 Offset/时间） | ❌ 不支持 | ✅ 支持 | ❌ 不支持 |
| **消息堆积** | ✅ 强（依赖磁盘，TB 级） | ⚠️ 弱（内存为主） | ✅ 强 | ⚠️ 弱 |
| **事务消息** | ✅ 支持 | ✅ 支持 | ✅ 支持 | ✅ 支持 |
| **死信队列** | ❌ 原生不支持 | ✅ 支持 | ✅ 支持 | ✅ 支持 |
| **协议** | 自研二进制协议 | AMQP | 自研 | AMQP/STOMP 等 |
| **适用场景** | 日志、流处理、大数据 | 业务解耦、可靠投递 | 电商、金融 | 传统企业系统 |
| **运维复杂度** | 中（需 ZK 或 KRaft） | 低 | 中 | 低 |

---

## 15. 常见面试题精选

### Q1：Kafka 如何保证消息不丢失？

**答**：三个层面同时保证：
- **Producer**：`acks=all`，`retries` 充足，`enable.idempotence=true`
- **Broker**：`replication.factor=3`，`min.insync.replicas=2`，`unclean.leader.election.enable=false`
- **Consumer**：关闭自动提交，业务处理完成后手动 commitSync

---

### Q2：Kafka 为什么高吞吐？

**答**：多个设计共同作用：
1. **顺序写磁盘**：Append-only，避免随机 I/O，磁盘顺序写性能接近内存
2. **Page Cache**：依赖 OS 缓存，写入内存后异步刷盘
3. **零拷贝（sendfile）**：消费消息时绕过用户态，减少数据拷贝次数
4. **批量压缩**：Producer/Consumer 端批量处理，减少网络请求次数
5. **分区并行**：多 Partition 并行读写

---

### Q3：Kafka 消费者 Rebalance 的触发条件和影响？

**答**：  
触发条件：消费者加入/退出/崩溃、心跳超时、Topic Partition 变化。  
影响：Rebalance 期间全组消费者暂停消费（Stop The World），影响消费延迟。  
优化：使用 `StickyAssignor` 或 `CooperativeStickyAssignor`（增量 Rebalance），设置 `group.instance.id` 实现静态成员避免频繁 Rebalance。

---

### Q4：消费者组和广播消费如何实现？

**答**：
- **消费者组（点对点）**：多个消费者使用同一 `group.id`，每条消息只被组内一个消费者消费
- **广播消费**：每个消费者使用不同的 `group.id`（或唯一的 group），每条消息被所有消费者都消费一次

---

### Q5：Kafka 中的 ISR 是什么？什么情况下会缩小？

**答**：ISR（In-Sync Replicas）是与 Leader 保持同步的副本集合。  
缩小情况：Follower 在 `replica.lag.time.max.ms`（默认30s）内未向 Leader 发送 Fetch 请求，或同步消息量落后过多，则被踢出 ISR。  
恢复：Follower 追上 Leader 后自动重新加入 ISR。

---

### Q6：Kafka 如何实现 Exactly-Once？

**答**：需要 Producer + Consumer 协同：
1. **Producer 开启幂等性**：`enable.idempotence=true`，防止 Broker 端重复写入
2. **开启事务**：`transactional.id` + `initTransactions()` + 原子提交
3. **Consumer 端**：`isolation.level=read_committed` 只读已提交消息
4. **将 Offset 提交纳入事务**：`sendOffsetsToTransaction()` 确保消费和生产原子化

完整 EOS 通常在 Kafka Streams 中使用，普通业务场景通过业务层幂等处理更实用。

---

### Q7：Kafka 的 HW 和 LEO 是什么关系？

**答**：
- **LEO（Log End Offset）**：每个副本已写入消息的最新 Offset + 1
- **HW（High Watermark）**：所有 ISR 副本中最小的 LEO，即所有 ISR 副本都已同步的位置
- Consumer 只能消费 HW 以下的消息，保证 Leader 切换后消费者不会读到丢失的消息

---

### Q8：Kafka 中 __consumer_offsets 是什么？

**答**：Kafka 内置的 Compact Topic，默认50个 Partition，用于存储消费者组的 Offset。Key 为 `<GroupId, Topic, Partition>`，Value 为 `OffsetAndMetadata`。Compact 策略保证每个 Key 只保留最新值。

---

### Q9：Kafka 和 ZooKeeper 是什么关系？新版本有什么变化？

**答**：传统模式下 ZooKeeper 负责：Broker 注册、Controller 选举、Topic 元数据存储。  
Kafka 2.8 引入 **KRaft 模式**（Kafka Raft），将元数据管理内置于 Kafka 自身，Kafka 3.x 正式推荐使用 KRaft。  
KRaft 优势：消除单点依赖、简化运维、支持更多 Partition（从数万提升到百万级）、启动更快。

---

### Q10：如何处理 Kafka 消息积压？

**答**：
1. **临时扩容消费者**：增加消费者实例（不能超过 Partition 数）
2. **增加 Partition 数**：需要同步增加消费者
3. **提高单 Consumer 处理能力**：
   - 增大 `max.poll.records`
   - 消费后异步多线程处理，注意手动提交 Offset 的线程安全
4. **降级非关键消息**：临时丢弃或降采样
5. **扩容下游服务**：确认是消费慢还是 Kafka 写入慢
6. **监控告警**：提前发现 Consumer Lag 增长趋势

---

### Q11：Kafka 分区数可以减少吗？

**答**：**不支持减少 Partition**。只能增加 Partition 数。因为减少 Partition 意味着部分消息数据需要删除或迁移，Kafka 目前不支持这种操作。如果需要减少，只能删除 Topic 并重建。

---

### Q12：说说 Kafka 的文件存储结构

**答**：每个 Partition 对应一个目录，目录下有多个 Segment，每个 Segment 包含：
- `.log`：实际消息数据，顺序追加写入
- `.index`：稀疏偏移量索引（offset → 文件物理位置）
- `.timeindex`：时间戳索引

查找消息时：先在 `.index` 二分查找最近的物理位置，再顺序扫描 `.log` 定位精确消息。Segment 大小由 `log.segment.bytes`（默认1GB）控制，达到阈值后滚动新 Segment。

---

*更新于 2026-04-26 | 涵盖 Kafka 2.x ~ 3.x*
