# CacheLab

基于访问轨迹的 Redis 缓存策略回放平台。C++20，单机验证。

当前进度：**M0（骨架与契约）**。设计见 `docs/CacheLab-design-v2.md`，排期见 `docs/CacheLab-plan.md`。

## 现在能跑什么

不装任何依赖，只用编译器：

```
g++ -std=c++20 -O2 -o /tmp/test_contract tests/unit/test_contract.cpp && /tmp/test_contract
g++ -std=c++20 -O2 -o /tmp/u1_paper     tests/unit/u1_paper.cpp     && /tmp/u1_paper
```

第一条验证事件结构体 16 字节、13 个事件类型、全序比较器、配置自检。
第二条算出 U1 的确定值并与设计文档比对，见 `tests/cases/u1.md`。

有 CMake 时：

```
cmake -B build -DCACHELAB_WITH_DEPS=OFF && cmake --build build && ctest --test-dir build -V
```

`-DCACHELAB_WITH_DEPS=OFF` 让构建跳过 redis-plus-plus / mysql-connector / simdjson，
M0 阶段不需要它们。

## 目录

```
core/proto/     事件契约、配置结构与自检
core/model/     缓存模型（LRU/TTL）、单飞表、排队器        M2–M3
core/trace/     轨迹编解码、分块、校验和                 M1–M2
server/         商品读写服务 + 内嵌 TraceWriter           M1
load/           按预定时刻发压的客户端                    M1
replay/         离线回放器                              M2
report/         Python 报告生成器                        M6
tests/unit/     契约与纸算表测试
tests/cases/    带期望值的验收用例
experiments/    双场景流量生成、快照、矩阵配置            M4
docs/           C4 图、JSON Schema、接口定义             M0–M7
```

## 依赖服务

```
docker compose up -d
```

起 redis 7.2（`allkeys-lru`、`maxmemory-samples 5`）与 mysql 8.3（`innodb_buffer_pool_size=1G`）。
Windows 上没有 docker 时先装 Docker Desktop 或走 WSL2，别在原生 Windows 上编
mysql-connector-c++，那会耗掉两天。

## 契约不可随便改

`core/proto/event.hpp` 的 16 字节布局是全仓公共契约。改字段要同步核算内存预算
（1800 万事件 × 16 B = 274.7 MiB）并更新 `docs/CacheLab-design-v2.md` §7.1。