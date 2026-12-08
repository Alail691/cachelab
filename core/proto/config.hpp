#pragma once

// 运行配置。字段名一律带单位后缀，缺单位视为错误（设计 §17）。
// 序列化到 experiment_configs.config_json，schema_version 随结构变更递增。

#include <cstdint>
#include <string>

namespace cachelab {

inline constexpr int kConfigSchemaVersion = 1;

struct CacheConfig {
    std::int64_t capacity_bytes     = 128LL * 1024 * 1024;  // 128 MiB
    std::int64_t ttl_us             = 300LL * 1000 * 1000;  // 5 min
    std::int64_t overhead_bytes     = 96;                   // 每 key 固定开销
    std::int32_t lru_samples        = 5;                    // 仅记录，供解释淘汰差异
    bool         allkeys_lru        = true;
};

struct DbConfig {
    std::int32_t pool_size          = 8;                    // N，服务台容量
    std::int64_t service_us         = 20'000;               // 常数服务时间
    std::string  service_dist       = "const";              // const | exp
    std::int32_t max_retries        = 0;
};

struct SingleFlightConfig {
    bool         enabled            = false;
    std::int64_t wait_timeout_us    = 200'000;              // 必须 > p99 service_us
    std::int32_t inflight_cap       = 4096;
};

struct ConsistencyConfig {
    // blind | version_check | delayed_double_delete
    std::string  fill_strategy      = "blind";
    std::int64_t delete_delay_us    = 500'000;
};

struct RunConfig {
    std::int32_t schema_version     = kConfigSchemaVersion;
    CacheConfig  cache;
    DbConfig     db;
    SingleFlightConfig sf;
    ConsistencyConfig consistency;
    std::uint64_t seed              = 0;
    std::string  scenario           = "spk";                // spk | sus
};

// 启动期自检。违反任何一条直接拒绝启动，不做降级。
// wait_timeout 短于服务时间会让合并退化为无合并加超时开销（用例 U6）。
constexpr bool validate(const RunConfig& c) noexcept {
    if (c.cache.capacity_bytes <= 0) return false;
    if (c.cache.ttl_us <= 0) return false;
    if (c.cache.overhead_bytes < 0) return false;
    if (c.db.pool_size <= 0) return false;
    if (c.db.service_us <= 0) return false;
    if (c.sf.inflight_cap <= 0) return false;
    if (c.sf.enabled && c.sf.wait_timeout_us < c.db.service_us) return false;
    return true;
}

}  // namespace cachelab