# Elasticsearch 中高级面试知识点全览

> 适用对象：5年以上后端工程师，准备中高级职位面试
> 更新时间：2026-04

---

## 目录

1. [核心概念与基础架构](#一核心概念与基础架构)
2. [索引与映射（Index & Mapping）](#二索引与映射)
3. [分析器与分词（Analyzer & Tokenizer）](#三分析器与分词)
4. [查询 DSL](#四查询-dsl)
5. [聚合（Aggregations）](#五聚合)
6. [写入原理与数据流转](#六写入原理与数据流转)
7. [搜索原理与相关性评分](#七搜索原理与相关性评分)
8. [集群、分片与副本](#八集群分片与副本)
9. [性能优化](#九性能优化)
10. [常见问题与故障排查](#十常见问题与故障排查)
11. [高频面试题精选](#十一高频面试题精选)

---

## 一、核心概念与基础架构

### 1.1 ES 与关系型数据库的类比

| Elasticsearch | 关系型数据库 |
|---|---|
| Index（索引） | Database（数据库）/ Table |
| Document（文档） | Row（行） |
| Field（字段） | Column（列） |
| Mapping | Schema（表结构） |
| Shard（分片） | Partition（分区） |
| Node（节点） | Server（服务器） |

> ⚠️ ES 7.x 起废弃了 Type 的概念（类似表），一个 Index 只有一种文档类型。

### 1.2 文档（Document）

- ES 中数据的最小单位，以 **JSON** 格式存储
- 每个文档有唯一的 `_id`，可手动指定或由 ES 自动生成（UUID）
- 核心元数据字段：
  - `_index`：所属索引
  - `_id`：文档唯一标识
  - `_source`：原始 JSON 数据
  - `_version`：版本号，用于乐观锁并发控制
  - `_seq_no` + `_primary_term`：代替旧版 `_version` 做并发控制（7.x+）

### 1.3 节点角色（Node Roles）

| 角色 | 说明 |
|---|---|
| **Master Node** | 负责集群元数据管理（创建/删除索引、分配分片），不负责数据读写 |
| **Data Node** | 存储数据，执行 CRUD 和搜索操作，资源消耗最大 |
| **Coordinating Node** | 接收客户端请求，路由到对应分片，合并结果返回（每个节点默认兼任） |
| **Ingest Node** | 在文档写入前做预处理（Pipeline），类似 ETL |
| **ML Node** | 运行机器学习任务 |

生产环境建议：**Master、Data、Coordinating 节点分离部署**，避免相互影响。

---

## 二、索引与映射

### 2.1 Mapping（映射）

Mapping 定义了索引中字段的数据类型和索引方式，分为：
- **Dynamic Mapping**：ES 自动推断字段类型（开发便利，生产慎用）
- **Explicit Mapping**：手动定义，推荐生产使用

#### Dynamic Mapping 的类型推断规则

| JSON 值 | 推断的 ES 类型 |
|---|---|
| `true` / `false` | `boolean` |
| 整数 | `long` |
| 浮点数 | `float` |
| 字符串（日期格式） | `date` |
| 普通字符串 | `text` + `keyword`（multi-field） |
| 对象 | `object` |
| 数组 | 取第一个元素类型 |

#### Dynamic 的三种模式

```json
{
  "mappings": {
    "dynamic": "strict"
  }
}
```

- `true`（默认）：自动添加新字段
- `false`：忽略未知字段（不报错，不索引，但 `_source` 保留）
- `strict`：遇到未知字段直接报错

### 2.2 常用数据类型

#### 文本类型

| 类型 | 说明 |
|---|---|
| `text` | 全文检索，经过分词，**不能用于排序/聚合** |
| `keyword` | 精确匹配，不分词，可用于排序、聚合、过滤 |

> **面试考点**：`text` vs `keyword` 的区别，以及什么时候用 `keyword`。
> 对于 email、status、tag 等字段，应使用 `keyword`。

**multi-field（多字段）示例：**

```json
{
  "title": {
    "type": "text",
    "analyzer": "ik_max_word",
    "fields": {
      "keyword": {
        "type": "keyword",
        "ignore_above": 256
      }
    }
  }
}
```

#### 数值类型

- `byte`, `short`, `integer`, `long`
- `float`, `double`, `half_float`, `scaled_float`
- 选择最小满足需求的类型，节省存储和提升性能

#### 日期类型

```json
{
  "created_at": {
    "type": "date",
    "format": "yyyy-MM-dd HH:mm:ss||yyyy-MM-dd||epoch_millis"
  }
}
```

#### 特殊类型

| 类型 | 说明 |
|---|---|
| `object` | 嵌套 JSON 对象（扁平化存储，查询时无法区分对象边界） |
| `nested` | 嵌套对象，独立索引每个子对象，支持精确的嵌套查询（性能开销更大） |
| `geo_point` | 地理坐标点，支持距离查询、地理围栏 |
| `geo_shape` | 复杂地理形状 |
| `ip` | IPv4/IPv6 地址 |
| `completion` | 用于搜索建议（Suggest） |
| `percolator` | 反向搜索（将查询存为文档） |

> **面试考点**：`object` vs `nested` 的区别
> - `object`：扁平化存储，如 `{user: [{name: "a", age: 1}, {name: "b", age: 2}]}` 存为 `user.name: [a,b]`，查询 name=a AND age=2 会误匹配
> - `nested`：每个子对象独立存储，可以精确匹配对象内字段组合

### 2.3 索引设置（Settings）

```json
{
  "settings": {
    "number_of_shards": 5,
    "number_of_replicas": 1,
    "refresh_interval": "1s",
    "index.max_result_window": 10000,
    "analysis": {
      "analyzer": {}
    }
  }
}
```

- `number_of_shards`：主分片数，**创建后不可修改**（需 Reindex）
- `number_of_replicas`：副本数，可动态修改
- `refresh_interval`：刷新间隔，数据写入多久后可被搜索到（默认 `1s`）

### 2.4 索引模板（Index Template）

用于自动为符合匹配规则的新索引应用预设 mapping 和 settings。

```json
PUT _index_template/my_template
{
  "index_patterns": ["logs-*"],
  "template": {
    "settings": { "number_of_shards": 3 },
    "mappings": { ... }
  },
  "priority": 100
}
```

### 2.5 Reindex

当需要修改分片数或字段类型时，需使用 Reindex 将数据迁移到新索引：

```json
POST _reindex
{
  "source": { "index": "old_index" },
  "dest": { "index": "new_index" }
}
```

配合 **Alias（别名）** 实现零停机切换：
1. 创建新索引 `new_index`
2. Reindex 数据到 `new_index`
3. 将别名 `my_alias` 从 `old_index` 切换到 `new_index`

---

## 三、分析器与分词

### 3.1 分析器组成

一个 Analyzer 由三部分组成：

```
Character Filters → Tokenizer → Token Filters
（字符过滤器）      （分词器）   （词项过滤器）
```

| 组件 | 作用 | 示例 |
|---|---|---|
| **Character Filters** | 预处理原始文本 | `html_strip`（去除HTML标签）、`mapping`（字符替换） |
| **Tokenizer** | 将文本切分为词项（Token） | `standard`、`ik_smart`、`whitespace` |
| **Token Filters** | 对词项进行过滤/转换 | `lowercase`、`stop`（停用词）、`synonym`（同义词） |

### 3.2 内置 Analyzer

| Analyzer | 说明 |
|---|---|
| `standard` | 默认，按 Unicode 标准分词，转小写，支持中文但按字切分 |
| `simple` | 按非字母字符切分，转小写 |
| `whitespace` | 按空格切分，不转小写 |
| `keyword` | 整个字段作为一个 Token（等同不分词） |
| `pattern` | 按正则表达式切分 |
| `language` | 特定语言分析器（english、french 等） |

### 3.3 中文分词（IK 分词器）

IK 是 ES 最常用的中文分词插件：

| 模式 | 说明 | 示例 |
|---|---|---|
| `ik_max_word` | 最细粒度拆分（用于索引） | "中华人民共和国" → 中华、人民、共和国、中华人民共和国... |
| `ik_smart` | 最粗粒度拆分（用于搜索） | "中华人民共和国" → 中华人民共和国 |

**最佳实践**：索引时用 `ik_max_word`，搜索时用 `ik_smart`，提升召回率同时保证精度。

```json
{
  "title": {
    "type": "text",
    "analyzer": "ik_max_word",
    "search_analyzer": "ik_smart"
  }
}
```

### 3.4 自定义分析器

```json
PUT /my_index
{
  "settings": {
    "analysis": {
      "char_filter": {
        "my_char_filter": {
          "type": "mapping",
          "mappings": ["& => and", "| => or"]
        }
      },
      "tokenizer": {
        "my_tokenizer": {
          "type": "pattern",
          "pattern": "\\s+"
        }
      },
      "filter": {
        "my_synonym": {
          "type": "synonym",
          "synonyms": ["elasticsearch, es", "java, jvm"]
        }
      },
      "analyzer": {
        "my_analyzer": {
          "type": "custom",
          "char_filter": ["my_char_filter"],
          "tokenizer": "my_tokenizer",
          "filter": ["lowercase", "my_synonym"]
        }
      }
    }
  }
}
```

### 3.5 分析器调试

```bash
GET /my_index/_analyze
{
  "analyzer": "ik_max_word",
  "text": "中华人民共和国成立于1949年"
}
```

---

## 四、查询 DSL

### 4.1 查询上下文 vs 过滤上下文

| 对比项 | Query Context | Filter Context |
|---|---|---|
| 作用 | 计算相关性评分（`_score`） | 是/否匹配，不计算评分 |
| 性能 | 较低（需计算分值） | 更高（可缓存，使用 bitset） |
| 使用场景 | 全文搜索 | 精确过滤（状态、时间范围、标签） |
| 关键字 | `query` | `filter`（在 `bool` 内） |

**最佳实践**：能用 filter 的尽量用 filter，提升性能并利用缓存。

### 4.2 全文搜索查询

#### match（全文匹配）

```json
{
  "query": {
    "match": {
      "title": {
        "query": "elasticsearch 搜索引擎",
        "operator": "or",
        "minimum_should_match": "75%"
      }
    }
  }
}
```

#### match_phrase（短语匹配）

```json
{
  "query": {
    "match_phrase": {
      "title": {
        "query": "elasticsearch 搜索",
        "slop": 1
      }
    }
  }
}
```

`slop`：允许词项间隔的最大移动次数，用于模糊短语匹配。

#### multi_match（多字段匹配）

```json
{
  "query": {
    "multi_match": {
      "query": "elasticsearch",
      "fields": ["title^3", "content", "tags"],
      "type": "best_fields"
    }
  }
}
```

`type` 类型：
- `best_fields`（默认）：取评分最高的字段分值
- `most_fields`：综合多个字段评分
- `cross_fields`：跨字段匹配（如 first_name + last_name）
- `phrase`：短语匹配

#### query_string（支持复杂语法）

```json
{
  "query": {
    "query_string": {
      "query": "(elasticsearch OR lucene) AND title:搜索",
      "default_field": "content"
    }
  }
}
```

### 4.3 精确查询

#### term（精确值匹配，不分词）

```json
{
  "query": {
    "term": {
      "status": { "value": "published" }
    }
  }
}
```

> ⚠️ `term` 查询 `text` 类型字段无效！因为 text 已分词，需用 `term` 查 `keyword` 字段。

#### terms（多值精确匹配，类似 IN）

```json
{
  "query": {
    "terms": {
      "status": ["published", "draft"]
    }
  }
}
```

#### range（范围查询）

```json
{
  "query": {
    "range": {
      "created_at": {
        "gte": "2024-01-01",
        "lte": "2024-12-31",
        "format": "yyyy-MM-dd"
      }
    }
  }
}
```

#### exists（字段存在性检查）

```json
{
  "query": {
    "exists": { "field": "email" }
  }
}
```

#### wildcard / prefix / regexp

```json
// 前缀查询（比 wildcard 性能好）
{ "query": { "prefix": { "username.keyword": "john" } } }

// 通配符（性能较差，避免前置通配符 *xxx）
{ "query": { "wildcard": { "username.keyword": "john*" } } }

// 正则
{ "query": { "regexp": { "username.keyword": "joh.*" } } }
```

### 4.4 复合查询

#### bool 查询（最重要！）

```json
{
  "query": {
    "bool": {
      "must": [
        { "match": { "title": "elasticsearch" } }
      ],
      "filter": [
        { "term": { "status": "published" } },
        { "range": { "created_at": { "gte": "2024-01-01" } } }
      ],
      "should": [
        { "term": { "tags": "hot" } }
      ],
      "must_not": [
        { "term": { "status": "deleted" } }
      ],
      "minimum_should_match": 1
    }
  }
}
```

| 子句 | 说明 |
|---|---|
| `must` | 必须匹配，计入评分 |
| `filter` | 必须匹配，**不计入评分**，可缓存 |
| `should` | 选择性匹配，匹配则提升评分 |
| `must_not` | 必须不匹配，不计入评分，可缓存 |

#### function_score（自定义评分）

```json
{
  "query": {
    "function_score": {
      "query": { "match": { "title": "elasticsearch" } },
      "functions": [
        {
          "filter": { "term": { "is_vip": true } },
          "weight": 5
        },
        {
          "field_value_factor": {
            "field": "click_count",
            "factor": 0.1,
            "modifier": "log1p",
            "missing": 1
          }
        },
        {
          "gauss": {
            "created_at": {
              "origin": "now",
              "scale": "30d",
              "decay": 0.5
            }
          }
        }
      ],
      "score_mode": "sum",
      "boost_mode": "multiply"
    }
  }
}
```

#### 其他复合查询

- `boosting`：正向/负向查询，降低不感兴趣内容的评分
- `dis_max`：取子查询最高分（类似 multi_match best_fields）
- `constant_score`：将 filter 结果包装成固定评分的 query

### 4.5 分页查询

#### from/size（浅分页）

```json
{
  "from": 0,
  "size": 20,
  "query": { ... }
}
```

> ⚠️ 深分页性能问题：`from=9990&size=10` 需要每个分片取 10000 条，再合并排序，内存和 CPU 开销极大。
> 默认最大 `from + size = 10000`（`index.max_result_window`）

#### search_after（深分页，推荐）

基于上一页最后一条文档的排序值进行分页，性能恒定：

```json
// 第一页
{
  "size": 10,
  "sort": [
    { "created_at": "desc" },
    { "_id": "asc" }
  ]
}

// 使用上一页最后一条的 sort 值作为 search_after
{
  "size": 10,
  "search_after": ["2024-01-15T10:00:00", "abc123"],
  "sort": [
    { "created_at": "desc" },
    { "_id": "asc" }
  ]
}
```

> 需要有稳定的排序字段（通常加 `_id` 保证唯一性），不支持随机跳页。

#### scroll（快照分页，适合大批量导出）

```json
// 初始化 scroll
GET /my_index/_search?scroll=5m
{
  "size": 1000,
  "query": { "match_all": {} }
}

// 使用 scroll_id 翻页
POST _search/scroll
{
  "scroll": "5m",
  "scroll_id": "DXF1ZXJ5..."
}
```

> ⚠️ scroll 创建的是快照，不反映新写入的数据；scroll 上下文占用内存，用完需手动清除。

### 4.6 高亮与建议

#### 高亮（highlight）

```json
{
  "query": { "match": { "content": "elasticsearch" } },
  "highlight": {
    "fields": {
      "content": {
        "pre_tags": ["<em>"],
        "post_tags": ["</em>"],
        "fragment_size": 150,
        "number_of_fragments": 3
      }
    }
  }
}
```

#### Suggest（搜索建议）

```json
// Term Suggester - 词项纠错
{
  "suggest": {
    "my_suggest": {
      "text": "elasticsearh",
      "term": {
        "field": "title",
        "suggest_mode": "missing"
      }
    }
  }
}

// Completion Suggester - 自动补全（需要 completion 类型字段）
{
  "suggest": {
    "title_suggest": {
      "prefix": "elasti",
      "completion": {
        "field": "title_suggest",
        "size": 5
      }
    }
  }
}
```

---

## 五、聚合

### 5.1 聚合类型概览

| 类型 | 说明 |
|---|---|
| **Metric Aggregations** | 计算数值指标（avg、max、min、sum、count） |
| **Bucket Aggregations** | 将文档分组到桶中（terms、date_histogram、range） |
| **Pipeline Aggregations** | 对其他聚合结果进行再处理 |

### 5.2 Metric 聚合

```json
{
  "aggs": {
    "avg_price": { "avg": { "field": "price" } },
    "max_price": { "max": { "field": "price" } },
    "min_price": { "min": { "field": "price" } },
    "total_sales": { "sum": { "field": "sales" } },
    "doc_count": { "value_count": { "field": "price" } },
    "price_stats": { "stats": { "field": "price" } },
    "price_percentiles": {
      "percentiles": {
        "field": "price",
        "percents": [25, 50, 75, 95, 99]
      }
    },
    "price_cardinality": {
      "cardinality": { "field": "brand.keyword" }
    }
  }
}
```

> `cardinality`：近似去重计数（HyperLogLog 算法），精度可配置，默认精度误差约 5%。

### 5.3 Bucket 聚合

#### terms（分组统计，类似 GROUP BY）

```json
{
  "aggs": {
    "by_category": {
      "terms": {
        "field": "category.keyword",
        "size": 10,
        "order": { "_count": "desc" }
      },
      "aggs": {
        "avg_price": { "avg": { "field": "price" } }
      }
    }
  }
}
```

#### date_histogram（时间分组）

```json
{
  "aggs": {
    "sales_by_day": {
      "date_histogram": {
        "field": "order_date",
        "calendar_interval": "day",
        "format": "yyyy-MM-dd",
        "time_zone": "+08:00",
        "min_doc_count": 0,
        "extended_bounds": {
          "min": "2024-01-01",
          "max": "2024-12-31"
        }
      }
    }
  }
}
```

#### range（范围分桶）

```json
{
  "aggs": {
    "price_ranges": {
      "range": {
        "field": "price",
        "ranges": [
          { "to": 100 },
          { "from": 100, "to": 500 },
          { "from": 500 }
        ]
      }
    }
  }
}
```

#### filter / filters（条件分桶）

```json
{
  "aggs": {
    "t_shirts": {
      "filter": { "term": { "type": "t-shirt" } },
      "aggs": {
        "avg_price": { "avg": { "field": "price" } }
      }
    }
  }
}
```

### 5.4 Pipeline 聚合

```json
{
  "aggs": {
    "sales_per_month": {
      "date_histogram": {
        "field": "date",
        "calendar_interval": "month"
      },
      "aggs": {
        "sales": { "sum": { "field": "price" } },
        "sales_deriv": {
          "derivative": { "buckets_path": "sales" }
        }
      }
    },
    "max_monthly_sales": {
      "max_bucket": { "buckets_path": "sales_per_month>sales" }
    },
    "avg_monthly_sales": {
      "avg_bucket": { "buckets_path": "sales_per_month>sales" }
    }
  }
}
```

### 5.5 聚合的性能注意事项

- `terms` 聚合默认只返回前 10 个桶，增大 `size` 会显著增加内存开销
- `fielddata` 需要开启才能对 `text` 字段做聚合（默认关闭，内存消耗大，应使用 `keyword`）
- 嵌套聚合层级不宜过深，每增加一层成本指数级增长
- 利用 `sampler` 聚合对大结果集采样后再聚合，提升响应速度

---

## 六、写入原理与数据流转

### 6.1 写入流程（Write Path）

```
客户端 → 任意节点（Coordinating Node）
           ↓ 路由计算：shard = hash(_id) % number_of_shards
        Primary Shard（主分片）
           ↓ 写入成功后并行同步
        Replica Shard（副本分片）× N
           ↓ 达到 wait_for_active_shards 后
        返回客户端成功
```

### 6.2 Lucene 写入机制（核心！）

#### 写入链路细节

```
Document
  ↓ 写入 In-Memory Buffer（内存缓冲区）
  ↓ 同时写入 Translog（事务日志，持久化保证）
  ↓ refresh（默认每1秒）
  ↓ Buffer 中的数据写入 Segment（内存中的倒排索引，此时可被搜索）
  ↓ flush（fsync）
  ↓ Segment 持久化到磁盘，Translog 清空
  ↓ merge（后台合并小 Segment 为大 Segment）
```

#### 关键概念

- **Segment**：Lucene 的最小存储单元，一旦创建不可修改（immutable）
- **Refresh**：将内存 Buffer 中的数据写入内存 Segment，使其可被搜索，ES 的"近实时"搜索（NRT）即来源于此
- **Flush**：将内存 Segment 通过 fsync 写入磁盘，并清空 Translog
- **Merge**：后台合并多个小 Segment 为大 Segment，减少文件句柄，提升搜索性能

#### Translog 的作用

- 在数据从内存 flush 到磁盘之前，保障数据不丢失（类似 WAL）
- 节点崩溃重启后，从 Translog 恢复尚未 flush 的数据
- `index.translog.durability`：
  - `request`（默认）：每次写入都 fsync translog，最安全但性能稍低
  - `async`：异步 fsync，性能更高但可能丢少量数据

### 6.3 删除与更新

- **删除**：在 `.del` 文件中标记该文档为已删除，Segment merge 时才真正物理删除
- **更新**：ES 没有真正的 update，而是先标记旧文档删除，再写入一条新文档（等同 delete + index）

### 6.4 写入性能优化策略

| 优化项 | 说明 |
|---|---|
| 批量写入（Bulk API） | 减少网络开销，单批 5-15MB 最优 |
| 调大 `refresh_interval` | 写入期间设为 `-1`（不自动 refresh），写完后再恢复 |
| 调大 `indices.memory.index_buffer_size` | 默认 10%，可适当调大 |
| 关闭副本写入期间 | 批量导入时设 `number_of_replicas: 0`，完成后再恢复 |
| 使用自动生成 `_id` | 避免 ES 查重，比自定义 ID 写入快 |
| 调整 `translog.durability` | 对可靠性要求不极端的场景可设为 `async` |

---

## 七、搜索原理与相关性评分

### 7.1 搜索流程（Query Phase + Fetch Phase）

**Query Phase（查询阶段）：**
1. Coordinating Node 将查询广播到所有相关分片（主或副本）
2. 每个分片本地执行查询，返回 Top N 的 `_id` 和 `_score`
3. Coordinating Node 合并所有分片结果，全局排序，确定最终 Top N 的 `_id`

**Fetch Phase（获取阶段）：**
4. Coordinating Node 向相应分片发送 Multi Get 请求，获取这 N 条文档的完整 `_source`
5. 合并结果返回给客户端

> 面试考点：为什么 ES 搜索是两阶段？因为在 Query Phase 不需要传输整个 `_source`，只传 ID 和分值，大幅减少网络传输。

### 7.2 相关性评分（BM25）

ES 7.x 起默认使用 **BM25** 算法（替代旧版 TF-IDF）：

```
BM25 Score = IDF × (TF × (k1 + 1)) / (TF + k1 × (1 - b + b × (dl / avgdl)))
```

- **IDF（逆文档频率）**：词在越少文档中出现，IDF 越高，越有区分性
- **TF（词频）**：词在文档中出现次数越多，分值越高（BM25 对高 TF 做了饱和处理）
- **dl / avgdl**：文档长度归一化，避免长文档获得不公平的优势
- **k1**（默认 1.2）：控制 TF 饱和速度
- **b**（默认 0.75）：控制文档长度归一化程度

**调整评分的方式：**
- `boost`：在查询时对特定字段或子查询提权
- `function_score`：自定义评分函数
- `rescore`：在 Top N 结果上做二次精排

### 7.3 倒排索引（Inverted Index）

倒排索引是 ES 高效全文搜索的核心数据结构：

```
词项（Term）  →  文档列表（Posting List）
"elasticsearch"  →  [doc_1, doc_5, doc_9]
"搜索"           →  [doc_1, doc_2, doc_8]
```

**Term Dictionary（词典）**：存储所有词项，使用 FST（有限状态转换器）数据结构，支持快速前缀查找且极省内存。

**Posting List**：每个词项对应的文档列表，包含文档 ID、词频、位置、偏移量等信息；使用 **Frame of Reference（FOR）** 压缩算法和 **Roaring Bitmaps** 提升存储和查询效率。

### 7.4 正排索引（Doc Values）

用于排序和聚合，是列式存储结构（类比 Parquet）：

- 所有非 `text` 类型默认开启 `doc_values`
- 如果某字段不需要排序/聚合，可设 `"doc_values": false` 节省空间

---

## 八、集群、分片与副本

### 8.1 集群状态

| 状态 | 说明 |
|---|---|
| `green` | 所有主分片和副本分片均正常分配 |
| `yellow` | 所有主分片正常，但至少一个副本分片未分配（可搜索，有数据丢失风险） |
| `red` | 至少一个主分片未分配（影响部分数据的读写） |

### 8.2 分片设计原则

**分片数如何确定？**

- 单个分片推荐大小：**20GB ~ 50GB**（官方推荐不超过 50GB）
- 分片过多：增加集群元数据管理开销，每次查询需协调更多分片
- 分片过少：无法充分利用多节点并行，单分片过大影响查询性能

**经验公式：**
```
主分片数 = max(数据总量 / 30GB, 节点数)
```

**副本数**：至少 1 个，既提高读吞吐（查询可路由到副本），又保证高可用。

### 8.3 分片路由

默认路由公式：
```
shard = hash(_routing) % number_of_shards
```

自定义路由（将相关数据路由到同一分片，减少跨分片查询）：
```bash
PUT /my_index/_doc/1?routing=user_123
{
  "user_id": "user_123",
  "content": "..."
}

GET /my_index/_search?routing=user_123
{
  "query": { "term": { "user_id": "user_123" } }
}
```

### 8.4 集群脑裂问题

**问题**：网络分区导致两组节点各自选举 Master，同时接受写入，数据产生冲突。

**解决方案**：`discovery.zen.minimum_master_nodes = (master候选节点数 / 2) + 1`

ES 7.x 使用新的 **Raft 共识算法**（`cluster.initial_master_nodes`），彻底解决脑裂问题。

### 8.5 集群扩容与缩容

**横向扩容（Scale Out）：**
1. 新增 Data Node，ES 自动触发分片重平衡（Rebalancing）
2. 分片迁移期间对服务影响极小

**缩容：**
1. 先排除节点：`PUT _cluster/settings {"transient": {"cluster.routing.allocation.exclude._ip": "1.2.3.4"}}`
2. 等待分片迁移完成（节点分片数变为 0）
3. 停止节点进程

### 8.6 跨集群搜索（Cross Cluster Search）

```json
PUT _cluster/settings
{
  "persistent": {
    "cluster.remote.my_remote_cluster.seeds": ["192.168.1.1:9300"]
  }
}

GET my_remote_cluster:my_index/_search
{
  "query": { "match_all": {} }
}
```

---

## 九、性能优化

### 9.1 写入性能优化

| 优化点 | 具体措施 |
|---|---|
| 批量写入 | 使用 Bulk API，每批 5~15MB，避免单条写入 |
| 刷新间隔 | 大批量导入时设 `refresh_interval: -1`，导入完成后恢复 |
| 副本 | 大批量导入时关闭副本，导入完成后开启并 `_forcemerge` |
| translog | 非关键场景设为 `async` |
| ID 策略 | 大批量写入使用自动生成 ID，避免 ES 做版本检查 |
| 线程池 | 调整 `write` 线程池大小，通常设为 CPU 核心数 |

### 9.2 搜索性能优化

#### 查询优化

- **优先使用 filter**：filter 结果可被缓存，重复查询直接命中 bitset 缓存
- **避免深分页**：使用 `search_after` 替代大 `from` 值
- **精简返回字段**：使用 `_source: ["field1", "field2"]` 或 `docvalue_fields`，减少 Fetch Phase 数据量
- **避免通配符前置**：`*keyword` 这类查询无法利用索引
- **使用 `filter` + `bool` 的 `must_not`**：比 `must + bool should` 性能更好

#### 索引设计优化

- 合理规划 Mapping，不用的字段设 `"index": false`
- 对于只做精确匹配的字段，用 `keyword` 并禁用 `norms`：`"norms": false`
- 不需要全文检索的字段：`"index": false`
- 不需要聚合/排序的字段：`"doc_values": false`

#### 硬件与配置

| 配置项 | 建议 |
|---|---|
| 内存 | ES 堆内存不超过 32GB（超过后 JVM 指针压缩失效）；留一半给 OS Page Cache（用于 Lucene 文件缓存） |
| 磁盘 | SSD 优先；RAID 0 提升吞吐（ES 靠副本保证可靠性） |
| Segment 合并 | `forceMerge` 到 1 个 Segment 对只读索引查询性能最优 |
| Circuit Breaker | 监控并调整熔断器阈值，防止 OOM |

#### Shard 数量对性能的影响

- 每个 Shard 是一个独立的 Lucene 实例，有固定的内存开销（约 1.5KB/分片）
- 过多分片导致：查询协调开销大、内存占用高、GC 压力大
- **建议**：每个节点的分片数不超过 **20个/GB heap**

### 9.3 JVM 调优

```bash
# jvm.options
-Xms16g
-Xmx16g   # 堆内存设置相同，避免运行时扩缩堆
-XX:+UseG1GC
-XX:G1HeapRegionSize=32m
```

- **不要超过 32GB heap**：JVM 对象指针压缩在 32GB 以下生效，超过后内存利用率反而下降
- 推荐使用 G1GC（ES 8.x 默认），ZGC 在超大堆时延迟更低

### 9.4 慢日志（Slow Log）

```json
PUT /my_index/_settings
{
  "index.search.slowlog.threshold.query.warn": "10s",
  "index.search.slowlog.threshold.query.info": "5s",
  "index.search.slowlog.threshold.fetch.warn": "1s",
  "index.indexing.slowlog.threshold.index.warn": "10s"
}
```

---

## 十、常见问题与故障排查

### 10.1 集群状态排查

```bash
# 集群健康状态
GET _cluster/health

# 查看未分配的分片
GET _cat/shards?h=index,shard,prirep,state,unassigned.reason&v

# 查看节点信息
GET _cat/nodes?v

# 查看索引信息
GET _cat/indices?v&s=store.size:desc

# 分片分配说明
GET _cluster/allocation/explain
```

### 10.2 常见问题

#### 问题1：集群 Yellow / Red

**原因排查：**
```bash
GET _cluster/allocation/explain
```
常见原因：
- 节点数不足以分配副本（单节点集群副本无法分配）
- 磁盘使用率超过水位线（默认 85% 低水位，95% 高水位）
- 节点离线导致主分片未分配

#### 问题2：写入拒绝（429 Too Many Requests）

- `write` 线程池队列满
- 解决：降低写入速率、增大 `thread_pool.write.queue_size`、扩容节点

#### 问题3：搜索超时

- 增大超时时间：`GET /my_index/_search?timeout=30s`
- 定位慢查询：检查慢日志
- 优化查询：避免 wildcard、深分页、过多 should 子句

#### 问题4：OOM（内存溢出）

- 检查 fielddata 使用：`GET _cat/fielddata?v`
- 设置 fielddata 熔断器：`indices.fielddata.circuit_breaker.limit: 40%`
- 避免对 text 字段做聚合，改用 keyword

#### 问题5：Mapping 冲突

- 不同文档中同名字段类型不一致
- 使用 `GET /my_index/_mapping` 查看当前 Mapping
- 通过 Reindex + 新 Mapping 解决

### 10.3 数据一致性

ES 是 **最终一致性** 系统：
- 写入成功后，refresh 之前（默认 1s 内）不可搜索
- 对实时性要求高的场景：写入后使用 `GET /index/_doc/{id}` 直接查询（走主分片，绕过搜索），或手动触发 refresh

**并发冲突控制：**
```bash
# 乐观锁：if_seq_no + if_primary_term
PUT /my_index/_doc/1?if_seq_no=5&if_primary_term=1
{
  "field": "value"
}
```

---

## 十一、高频面试题精选

### Q1：ES 的近实时（NRT）是如何实现的？

ES 每隔 `refresh_interval`（默认 1s）将内存 Buffer 中的数据写入内存 Segment，此时数据即可被搜索。因为这个过程不涉及 `fsync`，所以非常快（毫秒级）。这就是"近实时"——数据写入后最快约 1 秒内可被搜索到。

### Q2：ES 如何保证写入的数据不丢失？

通过 **Translog（事务日志）** 保证。数据写入内存 Buffer 的同时，同步写入 Translog（默认每次请求都 fsync）。节点崩溃重启后，从 Translog 恢复尚未 flush 到磁盘的数据。

### Q3：`term` 查询和 `match` 查询有什么区别？

- `term`：精确匹配，不对搜索词分词，直接在索引中查找该词项。适用于 `keyword`、数值、日期等类型。
- `match`：全文搜索，先对搜索词分词，再查找各词项，结果按相关性评分排序。适用于 `text` 类型。

### Q4：`object` 和 `nested` 类型有什么区别？

`object` 类型在 Lucene 层面会将嵌套对象扁平化存储，导致对象间的字段关联丢失，查询时可能出现跨对象的误匹配。`nested` 类型将每个子对象作为独立的隐式文档索引，查询时使用 `nested` 查询保证字段在同一对象内匹配，结果更精确，但存储和查询开销更大。

### Q5：如何实现 ES 的深分页？各方案的优缺点？

- **from + size**：简单直观，支持随机跳页，但深分页性能差（需从所有分片取 from+size 条再合并），最大 10000 条限制
- **scroll**：基于快照，适合全量导出，但不反映新数据，需维护 scroll 上下文，不支持实时业务场景
- **search_after**：基于上一页 sort 值翻页，性能恒定，适合实时业务，但不支持随机跳页

### Q6：ES 的分片数能动态修改吗？

**主分片数不能修改**（数据路由依赖于此），修改需通过 Reindex 到新索引实现。**副本分片数可以动态修改**。可以使用 `_split` 或 `_shrink` API 在已有分片数基础上成倍增减（有前提条件）。

### Q7：如何优化 ES 的写入性能？

1. 使用 **Bulk API** 批量写入，每批 5~15MB
2. 写入期间将 `refresh_interval` 设为 `-1`，写完后恢复
3. 批量导入期间将副本数设为 0，导入完成后恢复
4. 使用自动生成 `_id`，避免版本检查开销
5. 将 `translog.durability` 设为 `async`（非关键数据）

### Q8：什么是 ES 的倒排索引？

倒排索引将词项映射到包含该词项的文档列表。相比正排索引（文档→词项），倒排索引能够快速回答"哪些文档包含词项X？"的查询。ES 使用 FST 结构存储词典（Term Dictionary），使用 Frame of Reference 压缩算法和 Roaring Bitmaps 存储 Posting List，实现高效的内存和磁盘利用。

### Q9：ES 如何防止脑裂？

- **ES 7.x 以前**：设置 `discovery.zen.minimum_master_nodes = (候选 master 节点数 / 2) + 1`，确保选举 master 需要超过半数节点同意
- **ES 7.x 及以后**：引入新的 Raft-based 共识算法，通过 `cluster.initial_master_nodes` 配置初始主节点集，彻底解决脑裂问题

### Q10：ES 的 BM25 评分算法相比 TF-IDF 有什么优势？

BM25 对 TF 做了饱和处理——词出现 10 次的文档不会比出现 5 次的文档得分高出一倍，避免 TF-IDF 中词频过高导致评分失真的问题。同时引入了文档长度归一化参数 `b`，更合理地处理长短文档的评分差异。

### Q11：如何实现 ES 的索引零停机升级（Rolling Upgrade）？

1. 禁用分片自动分配：`cluster.routing.allocation.enable: none`
2. 执行 sync flush
3. 逐个节点：停止 ES → 升级 → 重启 → 等待节点加入集群
4. 恢复分片自动分配
5. 等待集群变为 green 后再升级下一个节点

### Q12：什么是 ES 的 Alias（别名），有什么用处？

Alias 是指向一个或多个索引的虚拟索引名。主要用途：
- **零停机 Reindex**：应用使用别名，切换别名指向新索引，对应用透明
- **索引分组**：一个别名指向多个索引，方便跨索引查询
- **过滤别名**：别名携带 filter，实现多租户隔离（不同用户看到不同数据子集）
- **写入别名**：指定唯一的写入目标索引（`"is_write_index": true`）

---

## 附录：ES 常用命令速查

```bash
# 集群健康
GET _cluster/health
GET _cluster/stats

# 节点信息
GET _cat/nodes?v
GET _nodes/stats

# 索引管理
GET _cat/indices?v&s=store.size:desc
DELETE /my_index
PUT /my_index/_alias/my_alias

# Mapping 查看
GET /my_index/_mapping

# 分析测试
GET /my_index/_analyze
{
  "analyzer": "ik_smart",
  "text": "测试文本"
}

# 强制合并（只读索引）
POST /my_index/_forcemerge?max_num_segments=1

# 刷新
POST /my_index/_refresh

# 清除缓存
POST /my_index/_cache/clear

# Reindex
POST _reindex
{
  "source": { "index": "old" },
  "dest": { "index": "new" }
}

# 查看慢日志配置
GET /my_index/_settings?filter_path=**.slowlog
```

---

*整理完毕，祝面试顺利！🎯*
