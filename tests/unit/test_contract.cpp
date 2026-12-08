// 契约自检。不依赖测试框架，直接编译运行，非零退出即失败。
// 目的：把设计文档里的结构约束变成可执行的断言，避免文档与代码各自漂移。

#include "../../core/proto/event.hpp"
#include "../../core/proto/config.hpp"

#include <cstdio>
#include <cstdlib>
#include <queue>
#include <vector>

static int g_fail = 0;

#define CHECK(cond)                                                          \
    do {                                                                     \
        if (!(cond)) {                                                       \
            std::printf("FAIL %s:%d  %s\n", __FILE__, __LINE__, #cond);      \
            ++g_fail;                                                        \
        }                                                                    \
    } while (0)

using namespace cachelab;

// 1. 布局与容量
static void test_layout() {
    CHECK(sizeof(Event) == 16);
    CHECK(alignof(Event) == 8);
    CHECK(kEventTypeCount == 13);

    // 16 B/事件的内存预算：1800 万事件 = 288,000,000 B = 274.7 MiB
    constexpr std::int64_t kEvents = 18'000'000;
    constexpr std::int64_t kBytes = kEvents * static_cast<std::int64_t>(sizeof(Event));
    std::printf("  事件数组 %.1f MiB（%.0f MB 十进制）\n", double(kBytes) / 1048576.0,
                double(kBytes) / 1e6);
    CHECK(kBytes == 288'000'000);

    // key_id 必须能覆盖 SUS 的 26 万 key
    Event e{};
    e.key_id = 262'143;
    CHECK(e.key_id == 262'143);
}

// 2. 全序：同一微秒内完成先于到达，到达按 seq 递增
static void test_ordering() {
    Event done{};
    done.t_us = 20'000;
    done.type = static_cast<std::uint8_t>(EventType::DbReadDone);
    done.seq_lo = 900;

    Event arrive{};
    arrive.t_us = 20'000;
    arrive.type = static_cast<std::uint8_t>(EventType::ReadArrive);
    arrive.seq_lo = 100;

    // 小根堆：最小者先出。完成(prio 0)应在到达(prio 2)之前。
    std::priority_queue<Event, std::vector<Event>, EventOrder> q;
    q.push(arrive);
    q.push(done);
    CHECK(q.top().type == static_cast<std::uint8_t>(EventType::DbReadDone));

    Event a1{};
    a1.t_us = 5;
    a1.type = static_cast<std::uint8_t>(EventType::ReadArrive);
    a1.seq_lo = 2;
    Event a2 = a1;
    a2.seq_lo = 1;

    std::priority_queue<Event, std::vector<Event>, EventOrder> q2;
    q2.push(a1);
    q2.push(a2);
    CHECK(q2.top().seq_lo == 1);

    // 时间优先于优先级：早 1 µs 的到达先于晚 1 µs 的完成
    Event early = arrive;
    early.t_us = 19'999;
    std::priority_queue<Event, std::vector<Event>, EventOrder> q3;
    q3.push(done);
    q3.push(early);
    CHECK(q3.top().t_us == 19'999);
}

// 3. 配置自检：等待上限短于服务时间必须拒绝
static void test_config_validation() {
    RunConfig ok;
    ok.sf.enabled = true;
    ok.consistency.fill_strategy = "version_check";
    CHECK(validate(ok));

    RunConfig bad_timeout = ok;
    bad_timeout.sf.wait_timeout_us = 5'000;  // < 20 ms 服务时间
    CHECK(!validate(bad_timeout));

    RunConfig bad_pool = ok;
    bad_pool.db.pool_size = 0;
    CHECK(!validate(bad_pool));

    RunConfig bad_cap = ok;
    bad_cap.cache.capacity_bytes = 0;
    CHECK(!validate(bad_cap));

    // 合并关闭时 wait_timeout 不参与校验
    RunConfig sf_off = bad_timeout;
    sf_off.sf.enabled = false;
    CHECK(validate(sf_off));
}

int main() {
    std::printf("contract checks\n");
    test_layout();
    test_ordering();
    test_config_validation();

    if (g_fail == 0) {
        std::printf("OK  all contract checks passed\n");
        return 0;
    }
    std::printf("FAILED  %d checks\n", g_fail);
    return 1;
}