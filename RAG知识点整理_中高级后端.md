# RAG 知识点全面整理
> 面向中高级后端工程师 · 面试复习版

---

## 目录

1. [RAG 基础概念](#一rag-基础概念)
2. [核心架构与流程](#二核心架构与流程)
3. [文档处理与分块策略](#三文档处理与分块策略)
4. [Embedding 技术](#四embedding-技术)
5. [向量数据库](#五向量数据库)
6. [检索策略](#六检索策略)
7. [Advanced RAG 优化技术](#七advanced-rag-优化技术)
8. [生成阶段优化](#八生成阶段优化)
9. [RAG 评估体系](#九rag-评估体系)
10. [工程实践与生产部署](#十工程实践与生产部署)
11. [主流框架对比](#十一主流框架对比)
12. [常见问题与解决方案](#十二常见问题与解决方案)
13. [高频面试题 & 参考答案](#十三高频面试题--参考答案)

---

## 一、RAG 基础概念

### 1.1 什么是 RAG

RAG（Retrieval-Augmented Generation，检索增强生成）是一种将**信息检索**与**大语言模型生成**相结合的技术范式。其核心思想是：在 LLM 生成回答之前，先从外部知识库中检索与问题相关的文档片段，再将这些片段作为上下文传入模型，从而提升回答的准确性和时效性。

**RAG 解决的核心问题：**
- LLM 的**知识截止**问题（训练数据有限）
- LLM 的**幻觉**（Hallucination）问题
- **私有/垂直领域知识**无法注入模型的问题
- 每次微调成本过高的问题

### 1.2 RAG vs 微调 vs Prompt Engineering

| 方案 | 适用场景 | 优点 | 缺点 |
|------|----------|------|------|
| Prompt Engineering | 通用问答、简单任务 | 零成本、灵活 | 上下文长度受限，不适合大量知识 |
| RAG | 知识库问答、文档检索、实时数据 | 知识可更新、可解释、成本低 | 链路复杂，检索质量影响最终效果 |
| 微调（Fine-tuning） | 特定风格/领域能力增强 | 模型能力内化 | 成本高、知识静态、需大量标注数据 |
| RAG + 微调 | 高质量垂直场景 | 能力与知识兼备 | 复杂度最高 |

### 1.3 RAG 的三个发展阶段

```
Naive RAG  →  Advanced RAG  →  Modular RAG
```

- **Naive RAG**：索引 → 检索 → 生成，流程简单，问题多
- **Advanced RAG**：引入预检索、后检索优化，提升检索精度
- **Modular RAG**：模块化可插拔，引入路由、记忆、工具调用等

---

## 二、核心架构与流程

### 2.1 标准 RAG 流程

```
┌─────────────────────────────────────────────────────────┐
│                    离线索引阶段                           │
│  原始文档 → 文档解析 → 文本分块 → Embedding → 向量存储   │
└─────────────────────────────────────────────────────────┘
                          ↓
┌─────────────────────────────────────────────────────────┐
│                    在线推理阶段                           │
│  用户Query → Query处理 → 向量检索 → 排序重排 → LLM生成  │
└─────────────────────────────────────────────────────────┘
```

### 2.2 各阶段详解

**离线阶段（数据准备）：**
1. **文档加载**：支持 PDF、Word、HTML、Markdown、数据库等多源格式
2. **文档解析**：提取纯文本、表格、图片（多模态）
3. **文本分块**：按语义/大小将文档切分为 Chunk
4. **向量化**：调用 Embedding 模型将 Chunk 转为向量
5. **存储**：写入向量数据库，建立索引

**在线阶段（查询处理）：**
1. **Query 理解**：意图识别、查询改写、多语言处理
2. **向量检索**：将 Query 向量化后做 ANN 近似最近邻搜索
3. **召回增强**：关键词检索（BM25）混合召回
4. **重排序（Rerank）**：Cross-Encoder 精排，提升 Top-K 相关性
5. **上下文构建**：将检索结果拼装为 Prompt
6. **LLM 生成**：模型基于上下文生成最终答案

### 2.3 系统组件全景图

```
用户端
  │
  ▼
API Gateway / 对话管理层
  │
  ├── Query 处理模块（改写/路由/意图识别）
  │
  ├── 检索模块
  │     ├── 向量检索（Dense Retrieval）
  │     ├── 关键词检索（Sparse/BM25）
  │     └── 混合检索 + Rerank
  │
  ├── 知识库管理模块
  │     ├── 文档解析服务
  │     ├── 分块 & Embedding 服务
  │     └── 向量数据库（Milvus/Weaviate/Qdrant等）
  │
  ├── LLM 调用模块（OpenAI/本地模型）
  │
  └── 日志 & 监控 & 评估模块
```

---

## 三、文档处理与分块策略

### 3.1 文档解析

不同格式有不同挑战：

| 格式 | 工具/方案 | 挑战点 |
|------|-----------|--------|
| PDF | PyMuPDF、pdfplumber、Unstructured | 扫描版需 OCR、复杂排版、表格提取 |
| Word/PPT | python-docx、python-pptx | 格式保留、嵌套结构 |
| HTML | BeautifulSoup、trafilatura | 噪声过滤（导航栏/广告） |
| Markdown | langchain TextLoader | 标题层级保留 |
| 表格/结构化数据 | pandas、Unstructured | 表格语义化描述 |
| 图片 | OCR（Tesseract/PaddleOCR）、多模态模型 | 图文混排 |

### 3.2 分块策略（Chunking）

分块是 RAG 中**最关键也最容易被忽视**的环节，直接影响检索召回率。

#### 3.2.1 固定大小分块（Fixed Size）
```python
# 最简单，按字符数切分
chunk_size = 512
chunk_overlap = 50  # 重叠防止边界信息丢失
```
- 优点：实现简单，性能稳定
- 缺点：可能在语义边界中间截断

#### 3.2.2 递归字符分块（Recursive Character）
LangChain 默认策略，按 `\n\n` → `\n` → ` ` 递归切分，尽量保留段落完整性。

#### 3.2.3 语义分块（Semantic Chunking）
基于句子 Embedding 相似度，在语义断点处切分：
```
计算相邻句子的余弦相似度，相似度骤降处作为分块边界
```
- 优点：语义完整性好
- 缺点：需要额外的 Embedding 计算，开销大

#### 3.2.4 文档结构分块（Structure-aware）
利用 Markdown 标题、HTML 标签等结构信息分块，保留层级关系。

#### 3.2.5 父子分块（Parent-Child / Small-to-Big）
```
父块（512 tokens）用于 LLM 上下文生成
子块（128 tokens）用于向量检索（更精准）
检索到子块 → 返回父块给 LLM
```
这是 Advanced RAG 的重要优化技巧，兼顾检索精度和上下文完整性。

#### 3.2.6 分块大小选择原则

| Chunk Size | 适用场景 | 特点 |
|-----------|----------|------|
| 128-256 tokens | 精确问答、关键词查询 | 精准但上下文少 |
| 512-1024 tokens | 综合问答 | 平衡点，最常用 |
| 1024+ tokens | 长文档摘要 | 上下文丰富但检索噪声多 |

**面试要点**：分块大小没有银弹，需要根据业务场景实验调优，通常通过评估集验证。

### 3.3 元数据增强

为每个 Chunk 附加元数据，支持过滤检索：
```json
{
  "text": "...",
  "metadata": {
    "source": "product_manual_v2.pdf",
    "page": 12,
    "chapter": "安装指南",
    "create_time": "2024-01-01",
    "doc_type": "manual",
    "language": "zh"
  }
}
```

---

## 四、Embedding 技术

### 4.1 核心概念

Embedding（嵌入）是将文本转换为高维稠密向量的过程，语义相近的文本在向量空间中距离更近。

```
"苹果手机怎么充电" → [0.12, -0.45, 0.78, ...]  (1536维)
"iPhone 如何充电"  → [0.13, -0.44, 0.76, ...]  (相近)
"今天天气不错"     → [-0.89, 0.23, -0.12, ...] (距离远)
```

### 4.2 主流 Embedding 模型

| 模型 | 维度 | 特点 | 适用 |
|------|------|------|------|
| text-embedding-3-large (OpenAI) | 3072 | 效果好，API调用 | 生产环境 |
| text-embedding-3-small (OpenAI) | 1536 | 性价比高 | 大规模场景 |
| BGE-M3 (BAAI) | 1024 | 多语言，开源，支持混合检索 | 中文场景首选 |
| BGE-large-zh (BAAI) | 1024 | 中文效果优秀 | 中文场景 |
| E5-mistral-7b | 4096 | 效果强但慢 | 高精度场景 |
| Nomic-embed | 768 | 开源，支持长文本 | 通用 |

### 4.3 Embedding 的技术原理

现代 Embedding 模型基于 Transformer 的**双塔模型（Bi-Encoder）**架构：

```
Query  → Encoder → q_vec
Doc    → Encoder → d_vec
相似度 = cosine(q_vec, d_vec)
```

**训练方式**：对比学习（Contrastive Learning），正样本对拉近距离，负样本对推远距离。

### 4.4 稀疏向量 vs 稠密向量

| | 稠密向量（Dense） | 稀疏向量（Sparse） |
|-|-----------------|------------------|
| 代表 | BERT/BGE Embedding | BM25/SPLADE |
| 维度 | 768-4096 | 词表大小（30000+） |
| 优势 | 语义理解强，同义词召回好 | 精确关键词匹配，可解释 |
| 劣势 | 对专有名词/术语效果差 | 无法处理语义相似 |
| 适用 | 语义搜索 | 精确查询、缩写/型号等 |

**生产实践**：混合检索（Hybrid Search）= 稠密检索 + 稀疏检索，通常效果最优。

### 4.5 向量归一化

向量检索前通常需要 L2 归一化：
```python
import numpy as np
vec = np.array([0.1, 0.5, -0.3, ...])
normalized = vec / np.linalg.norm(vec)
# 归一化后余弦相似度 = 点积
```

---

## 五、向量数据库

### 5.1 主流向量数据库对比

| 数据库 | 开源 | 部署方式 | 特点 | 适用规模 |
|--------|------|----------|------|----------|
| **Milvus** | ✅ | 独立/K8s | 功能最全，生产级，支持混合检索 | 亿级 |
| **Qdrant** | ✅ | 独立/K8s | Rust实现，性能优异，API友好 | 千万级 |
| **Weaviate** | ✅ | 独立/云 | GraphQL接口，支持多模态 | 千万级 |
| **Chroma** | ✅ | 嵌入式/独立 | 轻量，开发调试方便 | 百万级 |
| **Pinecone** | ❌ | 云服务 | 托管，运维省心 | 任意 |
| **pgvector** | ✅ | PostgreSQL扩展 | 与现有PG集成，无需新组件 | 百万级 |
| **Elasticsearch** | ✅ | 独立/K8s | 混合检索成熟，运维成本高 | 亿级 |
| **Redis** | ✅ | 独立 | 低延迟，适合缓存场景 | 千万级 |

### 5.2 索引类型

#### HNSW（Hierarchical Navigable Small World）
- 最主流的 ANN 索引算法
- 构建多层图结构，检索时从顶层粗检索逐层精细
- **参数**：`M`（每层连接数，越大精度越高内存越多）、`ef_construction`（构建时搜索范围）
- 优点：查询延迟低（<10ms），精度高（Recall>95%）
- 缺点：内存占用大，不支持删除（软删除）

#### IVF（Inverted File Index）
- 将向量空间聚类为多个簇（Voronoi cell），检索时只搜索最近的几个簇
- **参数**：`nlist`（簇数量）、`nprobe`（检索时搜索的簇数）
- 适合磁盘存储，内存占用小

#### IVF-PQ（Product Quantization）
- 在 IVF 基础上加向量压缩，显著降低内存
- 精度有损但可接受，适合超大规模场景

#### DiskANN
- 微软提出，支持 SSD 存储，亿级向量搜索
- 内存占用极低

### 5.3 相似度计算方式

| 度量方式 | 公式 | 适用场景 |
|----------|------|----------|
| 余弦相似度 | cos(θ) = a·b / (‖a‖‖b‖) | 最常用，方向相似度 |
| 点积 | a·b | 归一化向量等价余弦 |
| 欧氏距离 | ‖a-b‖₂ | 图像向量 |
| 曼哈顿距离 | ‖a-b‖₁ | 稀疏向量 |

### 5.4 向量数据库工程实践

**数据写入优化：**
```python
# 批量写入，避免逐条插入
batch_size = 1000
for i in range(0, len(chunks), batch_size):
    batch = chunks[i:i+batch_size]
    embeddings = embed_model.encode([c.text for c in batch])
    collection.insert(batch, embeddings)
```

**索引参数调优（HNSW）：**
```python
# 生产配置参考
{
    "index_type": "HNSW",
    "params": {
        "M": 16,              # 通常 8-64，越大精度越高
        "ef_construction": 200  # 通常 100-500
    },
    "metric_type": "COSINE"
}
```

**查询时的 ef 参数：**
```python
# ef 越大召回率越高但越慢，ef >= top_k
search_params = {"ef": 50}  # 一般设为 top_k 的 2-5 倍
results = collection.search(query_vec, top_k=10, params=search_params)
```

---

## 六、检索策略

### 6.1 检索方式全景

```
检索策略
├── 稠密检索（Dense）：向量相似度搜索
├── 稀疏检索（Sparse）：BM25 / TF-IDF 关键词
├── 混合检索（Hybrid）：稠密 + 稀疏融合
└── 结构化过滤（Filter）：元数据过滤 + 向量检索
```

### 6.2 BM25 关键词检索

BM25 是经典信息检索算法，适合精确关键词匹配：

```
BM25(D, Q) = Σ IDF(qᵢ) × [f(qᵢ,D) × (k₁+1)] / [f(qᵢ,D) + k₁×(1-b+b×|D|/avgdl)]
```

- `k₁`：词频饱和参数（通常 1.2-2.0）
- `b`：文档长度归一化参数（通常 0.75）
- IDF：逆文档频率，稀有词权重更高

**实现工具**：Elasticsearch、BM25s（Python纯实现）、rank_bm25

### 6.3 混合检索与 RRF 融合

**Reciprocal Rank Fusion (RRF)** 是最常用的多路结果融合算法：

```python
def rrf_fusion(results_list, k=60):
    """
    results_list: 多路检索结果列表，每路为 [(doc_id, score), ...]
    k: 平滑系数，通常 60
    """
    scores = {}
    for results in results_list:
        for rank, (doc_id, _) in enumerate(results):
            scores[doc_id] = scores.get(doc_id, 0) + 1 / (k + rank + 1)
    return sorted(scores.items(), key=lambda x: x[1], reverse=True)
```

**加权融合：**
```python
# 稠密检索权重 0.7，稀疏检索权重 0.3
final_score = 0.7 * dense_score + 0.3 * sparse_score
```

### 6.4 Rerank 重排序

初始检索（召回阶段）用双塔模型保证速度，Rerank 用 Cross-Encoder 精排保证质量：

```
双塔模型（Bi-Encoder）：Query和Doc分别编码，速度快，用于召回Top-N（如100条）
Cross-Encoder：Query和Doc拼接联合编码，精度高，用于精排Top-K（如10条）
```

**主流 Rerank 模型：**
- `BAAI/bge-reranker-v2-m3`：中文效果最好
- `cross-encoder/ms-marco-MiniLM-L6-v2`：英文轻量
- `Cohere Rerank API`：商业服务
- `jina-reranker-v2`：支持多语言

```python
# Rerank 示例
from FlagEmbedding import FlagReranker

reranker = FlagReranker('BAAI/bge-reranker-v2-m3')
pairs = [(query, doc) for doc in candidate_docs]
scores = reranker.compute_score(pairs)
ranked_docs = sorted(zip(candidate_docs, scores), key=lambda x: x[1], reverse=True)
```

### 6.5 元数据过滤

在向量检索时加入结构化过滤条件，缩小检索范围，提升精度：

```python
# Milvus 示例
results = collection.search(
    data=[query_embedding],
    anns_field="embedding",
    param={"metric_type": "COSINE", "ef": 50},
    limit=10,
    expr='doc_type == "manual" and create_time > "2024-01-01"'
)
```

---

## 七、Advanced RAG 优化技术

### 7.1 查询优化（Pre-Retrieval）

#### Query 重写（Query Rewriting）
用 LLM 将用户原始问题改写为更适合检索的形式：
```
原始：这个软件咋用啊
改写：该软件的使用教程和操作步骤
```

#### HyDE（Hypothetical Document Embeddings）
用 LLM 生成一个假设性答案文档，用该文档的 Embedding 做检索：
```
1. Query → LLM → 假设答案文档
2. 假设答案 → Embedding → 向量检索
3. 返回真实相关文档 → LLM 生成最终答案
```
适合长尾问题，但引入额外 LLM 调用成本。

#### Step-Back Prompting
将具体问题抽象为更高层的概念问题，先检索通用知识再检索具体知识：
```
具体：量子纠缠的数学表达式是什么？
抽象：量子力学的基本原理是什么？
```

#### Multi-Query / RAG Fusion
用 LLM 将单个问题扩展为多个子问题，分别检索再融合：
```python
sub_queries = llm.generate_queries(original_query, n=3)
all_results = []
for q in sub_queries:
    results = retriever.retrieve(q)
    all_results.extend(results)
final_results = rrf_fusion([all_results])
```

### 7.2 索引优化（Indexing Optimization）

#### 小块检索 + 大块生成（Small-to-Big）
- 索引时存储小块（128 tokens）用于检索
- 生成时返回对应大块（512 tokens）给 LLM
- 解决检索精度与上下文长度的矛盾

#### 文档摘要索引
对每个文档生成摘要，摘要和原文都存储：
- 摘要 Embedding 用于检索（语义密度高）
- 原文用于生成（信息完整）

#### 问题生成索引
对每个 Chunk 生成潜在的问题，将问题-Chunk 对存入索引：
```
原始文本："BGE-M3 支持超过 100 种语言"
生成问题："BGE-M3 支持多少种语言？"
检索时：用户问题 vs 索引中的问题（语义更接近）
```

#### 知识图谱增强（GraphRAG）
Microsoft 提出，将文档中的实体和关系提取为知识图谱，支持多跳推理：
```
传统 RAG：局部文本相似度检索
GraphRAG：实体关系图谱 + 社区摘要，全局理解更好
适合：需要多实体关联推理的场景（如研究报告分析）
```

### 7.3 后检索优化（Post-Retrieval）

#### 上下文压缩（Context Compression）
检索到的文档可能包含大量无关内容，压缩后送入 LLM：
```python
# LLM-based 压缩
compressed = llm.compress(
    question=query,
    context=retrieved_docs,
    instruction="只保留与问题相关的内容"
)
```

#### Long Context Reorder
研究发现 LLM 对放在中间的内容注意力更弱（"迷失在中间"问题）。将最相关的文档放在开头和结尾：
```python
def reorder_for_llm(docs):
    # 奇数位置放高分，偶数位置放低分
    result = []
    for i, doc in enumerate(docs):
        if i % 2 == 0:
            result.insert(0, doc)
        else:
            result.append(doc)
    return result
```

#### Self-RAG
模型主动判断是否需要检索，以及检索结果是否相关，生成时加入特殊 token 控制流程。

---

## 八、生成阶段优化

### 8.1 Prompt 构建

```python
RAG_PROMPT_TEMPLATE = """你是一个专业的问答助手。请根据以下检索到的参考资料回答用户问题。

参考资料：
{context}

用户问题：{question}

回答要求：
1. 只根据参考资料中的信息回答
2. 如果参考资料中没有相关信息，请直接说明
3. 回答要简洁准确，避免重复

回答："""
```

### 8.2 引用来源

让 LLM 在回答时标注来源，提升可信度：
```python
# 给每个 chunk 编号
context = ""
for i, doc in enumerate(retrieved_docs):
    context += f"[{i+1}] {doc.text}\n\n"

# Prompt 要求引用
instruction = "回答时请用[数字]标注信息来源，如：某功能[1]可以..."
```

### 8.3 流式输出（Streaming）

```python
# OpenAI 流式输出
async def stream_rag_answer(query: str, context: str):
    messages = build_rag_prompt(query, context)
    async for chunk in await openai_client.chat.completions.create(
        model="gpt-4o",
        messages=messages,
        stream=True
    ):
        if chunk.choices[0].delta.content:
            yield chunk.choices[0].delta.content
```

### 8.4 拒答机制

当检索结果相关性低时，应拒绝回答而非胡说：
```python
def should_answer(retrieved_docs, query, threshold=0.5):
    max_score = max(doc.score for doc in retrieved_docs)
    if max_score < threshold:
        return False, "抱歉，我在知识库中没有找到与您问题相关的信息。"
    return True, None
```

---

## 九、RAG 评估体系

### 9.1 评估维度

RAG 系统需要分层评估：

```
端到端评估：最终回答质量
    ├── 检索评估：检索召回率/精度
    └── 生成评估：答案准确性/相关性/完整性
```

### 9.2 检索评估指标

| 指标 | 说明 | 计算方式 |
|------|------|----------|
| **Recall@K** | Top-K 中包含相关文档的比例 | 相关文档数 / 总相关文档数 |
| **Precision@K** | Top-K 中相关文档的占比 | Top-K中相关文档数 / K |
| **MRR** (Mean Reciprocal Rank) | 第一个相关文档的排名倒数均值 | 1/rank |
| **NDCG** | 考虑排序位置的归一化折损累积增益 | 复杂但全面 |
| **Hit Rate** | 至少召回1个相关文档的查询比例 | 常用于 RAG 评估 |

### 9.3 生成评估指标

#### 基于参考答案的指标
- **ROUGE**：基于 N-gram 重叠（文本摘要常用）
- **BLEU**：机器翻译质量评估
- **BERTScore**：基于 BERT 的语义相似度评估

#### 无参考答案的 LLM-as-Judge 指标（主流）

| 指标 | 说明 |
|------|------|
| **Faithfulness（忠实度）** | 答案是否忠于检索到的上下文，不产生幻觉 |
| **Answer Relevancy（答案相关性）** | 答案是否回答了用户问题 |
| **Context Relevancy（上下文相关性）** | 检索内容是否与问题相关 |
| **Context Recall（上下文召回）** | 需要的信息是否都被检索到 |

### 9.4 主流评估框架

| 框架 | 特点 |
|------|------|
| **RAGAS** | 专为 RAG 设计，4个核心指标，与 LangChain/LlamaIndex 集成 |
| **TruLens** | 可观测性平台，支持 RAG 追踪评估 |
| **DeepEval** | 单元测试风格，支持 CI/CD 集成 |
| **LlamaIndex Eval** | 内置评估工具链 |

```python
# RAGAS 使用示例
from ragas import evaluate
from ragas.metrics import faithfulness, answer_relevancy, context_recall

result = evaluate(
    dataset=eval_dataset,  # questions, contexts, answers, ground_truths
    metrics=[faithfulness, answer_relevancy, context_recall]
)
print(result)
# {'faithfulness': 0.87, 'answer_relevancy': 0.92, 'context_recall': 0.78}
```

### 9.5 评估数据集构建

```python
# 自动生成问答对
def generate_eval_dataset(chunks, llm):
    qa_pairs = []
    for chunk in chunks:
        questions = llm.generate(
            f"根据以下文本生成3个问题：{chunk.text}"
        )
        for q in questions:
            answer = llm.generate(f"根据文本回答：{q}\n文本：{chunk.text}")
            qa_pairs.append({
                "question": q,
                "ground_truth": answer,
                "context": chunk.text,
                "source": chunk.metadata["source"]
            })
    return qa_pairs
```

---

## 十、工程实践与生产部署

### 10.1 系统架构设计

#### 高可用架构

```
                    Load Balancer
                         │
              ┌──────────┼──────────┐
              ▼          ▼          ▼
           RAG服务    RAG服务    RAG服务
              │
    ┌─────────┼─────────┐
    ▼         ▼         ▼
向量数据库   LLM API   文档服务
(Milvus)  (OpenAI/  (MinIO/OSS)
  主从      本地模型)
```

#### 异步文档处理流水线

```
文档上传 → 消息队列（Kafka/RabbitMQ）→ Worker
                                        ├── 文档解析
                                        ├── 文本分块
                                        ├── Embedding（可并行）
                                        └── 写入向量库
```

### 10.2 性能优化

#### Embedding 计算优化
```python
# 1. 批量编码，减少 API 调用次数
embeddings = embed_model.encode(
    texts,
    batch_size=64,
    show_progress_bar=True
)

# 2. 本地 GPU 加速
from sentence_transformers import SentenceTransformer
model = SentenceTransformer('BAAI/bge-m3', device='cuda')

# 3. 缓存相同文本的 Embedding
@lru_cache(maxsize=10000)
def get_embedding(text: str) -> List[float]:
    return embed_model.encode(text).tolist()
```

#### 查询 Embedding 缓存
```python
import redis
import hashlib

redis_client = redis.Redis()

def get_query_embedding(query: str) -> List[float]:
    cache_key = f"emb:{hashlib.md5(query.encode()).hexdigest()}"
    cached = redis_client.get(cache_key)
    if cached:
        return json.loads(cached)
    embedding = embed_model.encode(query).tolist()
    redis_client.setex(cache_key, 3600, json.dumps(embedding))
    return embedding
```

#### 检索结果缓存
```python
# 对热门问题缓存完整 RAG 响应
@cache(ttl=300)  # 5分钟缓存
def cached_rag_retrieve(query: str, filters: dict) -> List[Document]:
    ...
```

### 10.3 并发与限流

```python
import asyncio
from asyncio import Semaphore

# LLM API 限流（防止超出 TPM 限制）
llm_semaphore = Semaphore(10)  # 最多 10 个并发 LLM 请求

async def rag_query(question: str) -> str:
    # 检索可以并发
    retrieved_docs = await async_retrieve(question)
    
    # LLM 生成需要限流
    async with llm_semaphore:
        answer = await llm.agenerate(question, retrieved_docs)
    
    return answer
```

### 10.4 监控与可观测性

**关键指标监控：**
```
延迟指标：
  - Embedding 耗时（P50/P95/P99）
  - 向量检索耗时
  - Rerank 耗时
  - LLM 首 Token 延迟（TTFT）
  - LLM 总生成时间

质量指标：
  - 检索平均分数
  - 拒答率
  - 用户反馈评分（点赞/踩）

系统指标：
  - QPS
  - 错误率
  - 向量库连接池状态
```

**链路追踪：**
```python
# LangSmith / LangFuse / Phoenix 等可观测平台
from langfuse import Langfuse

langfuse = Langfuse()

with langfuse.trace(name="rag_query") as trace:
    with trace.span(name="retrieval") as span:
        docs = retriever.retrieve(query)
        span.update(output={"num_docs": len(docs)})
    
    with trace.span(name="generation") as span:
        answer = llm.generate(query, docs)
```

### 10.5 多租户与权限控制

```python
# 按租户隔离向量数据
class TenantAwareRetriever:
    def retrieve(self, query: str, tenant_id: str, user_id: str):
        # 方案1：Collection 隔离（数据完全隔离，运维复杂）
        collection_name = f"tenant_{tenant_id}"
        
        # 方案2：Partition 隔离（同一 Collection 不同分区）
        partition_name = f"partition_{tenant_id}"
        
        # 方案3：元数据过滤（灵活，但可能跨租户数据泄露风险）
        filter_expr = f'tenant_id == "{tenant_id}"'
        
        # 行级权限：用户只能看到有权限的文档
        doc_ids = get_user_permitted_docs(user_id)
        filter_expr += f' and doc_id in {doc_ids}'
```

### 10.6 增量更新策略

```python
# 文档更新时的处理策略
class DocumentUpdateStrategy:
    
    def full_update(self, doc_id: str, new_content: str):
        """全量更新：删旧插新，数据一致性高但耗时"""
        self.delete_by_doc_id(doc_id)
        chunks = self.chunk(new_content)
        self.insert(chunks)
    
    def incremental_update(self, doc_id: str, diff):
        """增量更新：只处理变化部分，速度快但实现复杂"""
        changed_sections = self.detect_changes(doc_id, diff)
        for section in changed_sections:
            self.delete_chunks(section.old_chunk_ids)
            self.insert_chunks(self.chunk(section.new_text))
    
    def versioned_update(self, doc_id: str, new_content: str, version: str):
        """版本化：保留历史版本，支持版本查询"""
        chunks = self.chunk(new_content)
        for chunk in chunks:
            chunk.metadata["version"] = version
            chunk.metadata["is_latest"] = True
        self.mark_old_as_outdated(doc_id)
        self.insert(chunks)
```

---

## 十一、主流框架对比

### 11.1 LangChain vs LlamaIndex

| 维度 | LangChain | LlamaIndex |
|------|-----------|------------|
| 定位 | 通用 LLM 应用框架 | 专注数据索引与 RAG |
| RAG 能力 | 完整链路，组件丰富 | 更深入的索引优化，数据连接器多 |
| 学习曲线 | 较陡，抽象层多 | 相对平缓 |
| 社区生态 | 极丰富 | 丰富，专注数据 |
| 生产稳定性 | 版本迭代快，Breaking Change 多 | 相对稳定 |
| 适合场景 | 复杂 Agent、工作流 | 文档问答、知识库 |

### 11.2 LangChain 核心 RAG 组件

```python
from langchain.document_loaders import PyPDFLoader
from langchain.text_splitter import RecursiveCharacterTextSplitter
from langchain_openai import OpenAIEmbeddings
from langchain_community.vectorstores import Milvus
from langchain.chains import RetrievalQA

# 完整 RAG 链路
loader = PyPDFLoader("document.pdf")
docs = loader.load()

splitter = RecursiveCharacterTextSplitter(chunk_size=512, chunk_overlap=50)
chunks = splitter.split_documents(docs)

embeddings = OpenAIEmbeddings()
vectorstore = Milvus.from_documents(chunks, embeddings)

retriever = vectorstore.as_retriever(search_kwargs={"k": 5})
qa_chain = RetrievalQA.from_chain_type(llm=llm, retriever=retriever)

answer = qa_chain.invoke({"query": "问题"})
```

### 11.3 Haystack

专注于企业级搜索和 RAG，管道（Pipeline）模式设计清晰，适合生产环境。

### 11.4 自研 vs 框架选择建议

| 场景 | 建议 |
|------|------|
| 快速原型验证 | LlamaIndex / LangChain |
| 生产级简单 RAG | 自研核心链路 + 框架组件按需 |
| 复杂 Agent 系统 | LangGraph / AutoGen |
| 对性能/定制要求极高 | 完全自研 |

---

## 十二、常见问题与解决方案

### 12.1 检索召回率低

**症状**：找不到相关文档，或找到的文档不准确
**原因排查：**
- [ ] 分块粒度不合适（太大或太小）
- [ ] Embedding 模型与业务域不匹配
- [ ] 专有名词/缩写无法语义匹配
- [ ] top_k 设置太小

**解决方案：**
1. 引入 BM25 混合检索（解决专有名词问题）
2. 对专业领域进行 Embedding 微调
3. 增加 Query 改写/扩展
4. 调大 top_k 后用 Rerank 筛选

### 12.2 幻觉问题（Hallucination）

**症状**：模型回答的内容在检索文档中不存在
**解决方案：**
1. 加强 Prompt 约束（只根据上下文回答）
2. 低相关度时拒答
3. 用 RAGAS Faithfulness 指标监控
4. RAG + 事实验证 Agent

### 12.3 上下文窗口溢出

**症状**：检索内容过多超出 LLM 上下文限制
**解决方案：**
1. 减少 top_k
2. 上下文压缩
3. 使用长上下文模型（Claude 200k / Gemini 1M）
4. Map-Reduce 分批处理

### 12.4 检索到不相关文档

**症状**：噪声文档干扰 LLM 生成，答案质量下降
**解决方案：**
1. 相关性阈值过滤
2. Rerank 后只取高分文档
3. 元数据过滤缩小检索范围
4. 分库检索（不同业务域用不同知识库）

### 12.5 多文档矛盾

**症状**：不同文档包含矛盾信息，LLM 不知如何取舍
**解决方案：**
1. 文档时效性元数据 + 优先使用最新文档
2. Prompt 中明确说明处理策略
3. 将矛盾信息呈现给用户自行判断

### 12.6 中文分词问题

**症状**：中文 BM25 检索效果差
**解决方案：**
1. 使用 jieba/HanLP 分词
2. 使用支持中文的向量模型（BGE、M3E）
3. Elasticsearch 配置中文分词器（IK Analyzer）

---

## 十三、高频面试题 & 参考答案

### Q1：RAG 和微调有什么区别？什么时候用哪个？

**答**：
- **RAG** 是在推理时动态检索外部知识注入上下文，知识可实时更新，适合知识频繁变化、需要溯源、私有数据场景。成本低，无需训练。
- **微调** 是将知识内化进模型参数，适合特定风格/格式要求、特定任务能力增强。知识静态，更新需重新训练。
- **实践中**：优先考虑 RAG，若 RAG 效果不满足（如特定领域语言风格、复杂推理），再考虑微调或 RAG+微调结合。

---

### Q2：RAG 中 Chunk 大小如何选择？

**答**：没有固定答案，需根据以下因素权衡：
1. **查询类型**：精确问答用小块（128-256），综合分析用大块（512-1024）
2. **Embedding 模型的最大长度**：不超过模型 max_tokens
3. **LLM 上下文限制**：top_k × chunk_size < context_window
4. **实验调优**：用评估集对比不同 chunk_size 的 Recall@K

最佳实践：采用父子分块，小块检索 + 大块生成。

---

### Q3：如何解决 RAG 的幻觉问题？

**答**：
1. **Prompt 层面**：明确要求"只根据以下资料回答，如资料中没有请说不知道"
2. **检索层面**：设置相关度阈值，低于阈值直接拒答
3. **验证层面**：生成后用 NLI 模型验证答案是否有文档支撑（Faithfulness 检测）
4. **引用层面**：要求模型标注来源，便于用户核实

---

### Q4：向量数据库的 HNSW 索引原理是什么？

**答**：
HNSW（层次化可导航小世界图）是一种多层图结构索引：
- 底层包含所有节点，每个节点连接到最近的 M 个邻居
- 高层是底层的子集，节点更少，相当于"高速路"
- 检索时从最高层开始贪婪搜索，逐层向下精细化
- 时间复杂度约为 O(log N)，可在毫秒级完成亿级向量检索
- 关键参数：M（邻居数，影响图密度）和 ef（搜索宽度，影响召回与速度的权衡）

---

### Q5：如何评估一个 RAG 系统的质量？

**答**：
从三个层次评估：
1. **检索评估**：Hit Rate、MRR、NDCG，需要标注数据集
2. **生成评估（LLM-as-Judge）**：
   - Faithfulness：答案是否基于检索内容
   - Answer Relevancy：答案是否回答了问题
   - Context Recall：相关信息是否被检索到
3. **业务指标**：用户满意度、点踩率、问题解决率

使用 RAGAS 框架可以自动化上述大多数评估。

---

### Q6：混合检索是什么？为什么比单一向量检索效果好？

**答**：
混合检索结合**稠密检索（向量）** 和**稀疏检索（BM25）**：
- 稠密检索：语义理解强，能处理同义词、近义词
- 稀疏检索：精确关键词匹配，适合专有名词、代码、型号等
- 两者互补：向量检索可能漏掉精确关键词匹配，BM25 不理解语义
- 融合方式：通常用 RRF（倒数排名融合）合并两路结果
- 实验结果：混合检索在大多数基准测试中优于任一单独方法

---

### Q7：RAG 系统在高并发场景下如何优化？

**答**：
1. **Query Embedding 缓存**：Redis 缓存高频问题的向量，避免重复计算
2. **检索结果缓存**：对相同 Query+Filter 的检索结果缓存（TTL 几分钟）
3. **异步并发**：向量检索和关键词检索并行执行
4. **连接池**：向量数据库连接池复用
5. **LLM 限流**：Semaphore 控制并发 LLM 请求数，防止 API 超限
6. **批处理**：文档入库时批量 Embedding，减少模型调用次数
7. **水平扩展**：RAG 服务无状态，可水平扩展

---

### Q8：如何处理多轮对话中的 RAG？

**答**：
多轮对话中，用户问题可能依赖上下文，直接用当前问题检索效果差：

1. **对话历史压缩**：用 LLM 将多轮对话压缩为一个独立问题
```python
standalone_question = llm.generate(
    f"对话历史：{history}\n当前问题：{question}\n"
    "请将当前问题改写为一个独立的、完整的问题"
)
```
2. **历史感知检索**：将最近几轮 Q&A 一起送入检索
3. **记忆模块**：维护对话摘要或实体状态，辅助检索

---

### Q9：GraphRAG 和传统 RAG 的区别？

**答**：
- **传统 RAG**：基于文本块的局部语义检索，适合"找到具体段落"的问题
- **GraphRAG**（微软）：将文档中实体关系提取为知识图谱，支持全局理解和多跳推理
- **GraphRAG 优势**：回答"某公司的所有关联企业"、"事件链路分析"等需要跨文档关联的问题
- **GraphRAG 代价**：构建图谱成本高（需要 LLM 提取实体关系），查询延迟大
- **适用场景**：大型文档语料库的全局问答（如研报、法律文书分析）

---

### Q10：如何设计一个支持百亿级向量的 RAG 系统？

**答**：
1. **索引选型**：IVF-PQ 或 DiskANN（支持磁盘存储，内存占用可控）
2. **分库分表**：按业务域/租户分片存储，每个分片独立索引
3. **分级存储**：热数据（高频访问）用 HNSW on RAM，冷数据用 IVF on SSD
4. **预过滤**：用元数据过滤大幅缩小检索范围
5. **向量压缩**：Scalar Quantization / Product Quantization 降低存储和内存
6. **分布式部署**：Milvus 分布式集群，多副本保证可用性
7. **异步构建索引**：写入和索引构建异步进行，不阻塞查询

---

## 附录：推荐学习资源

| 资源 | 类型 | 说明 |
|------|------|------|
| [RAGAS 文档](https://docs.ragas.io) | 文档 | RAG 评估框架 |
| [LlamaIndex 文档](https://docs.llamaindex.ai) | 文档 | 索引优化技术 |
| [Advanced RAG Techniques](https://arxiv.org/abs/2312.10997) | 论文 | RAG 综述 |
| [GraphRAG Paper](https://arxiv.org/abs/2404.16130) | 论文 | 微软 GraphRAG |
| [Self-RAG Paper](https://arxiv.org/abs/2310.11511) | 论文 | 自适应检索 |
| [BGE-M3 Paper](https://arxiv.org/abs/2402.03216) | 论文 | 多功能嵌入模型 |
| Milvus 官方文档 | 文档 | 生产级向量数据库 |

---

> 整理时间：2026-04 · 适用模型：GPT-4o / Claude 3.5+ / Qwen2.5 等主流 LLM
> 如有错误欢迎指正，持续更新中 ✍️
