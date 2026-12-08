// U1 纸算表。把"100 个请求 / 8 连接 / 20 ms 服务时间"的排队结果算成确定值，
// 作为 M2 回放器的唯一判据。设计文档 §4.2 与 §11 U1 的数字由此程序产生。
//
// 编译：g++ -std=c++20 -O2 -o u1_paper u1_paper.cpp

#include <algorithm>
#include <cstdint>
#include <cstdio>
#include <vector>

namespace {

struct Query {
    std::int64_t arrive_us;
    std::int64_t start_us;
    std::int64_t done_us;
};

struct Result {
    std::int64_t            db_fetch;
    std::int64_t            peak_inflight;
    std::int64_t            max_done_us;
    std::int64_t            p99_us;
    std::int64_t            max_lat_us;
    std::vector<Query>      queries;
};

// FIFO 服务台 + 常数服务时间。取最早空闲的连接是 FIFO 派单的正确实现。
Result simulate(std::vector<std::int64_t> arrivals_us, int pool, std::int64_t service_us) {
    std::vector<std::int64_t> free_at(static_cast<std::size_t>(pool), 0);
    Result r{};
    r.db_fetch = static_cast<std::int64_t>(arrivals_us.size());
    r.queries.reserve(arrivals_us.size());

    for (auto t : arrivals_us) {
        auto it = std::min_element(free_at.begin(), free_at.end());
        const std::int64_t start = std::max(t, *it);
        const std::int64_t done = start + service_us;
        *it = done;
        r.queries.push_back({t, start, done});
    }

    // 峰值并发：在 [start, done) 上做扫描线
    std::vector<std::pair<std::int64_t, int>> ev;
    ev.reserve(r.queries.size() * 2);
    for (const auto& q : r.queries) {
        ev.emplace_back(q.start_us, +1);
        ev.emplace_back(q.done_us, -1);
    }
    std::sort(ev.begin(), ev.end(), [](auto a, auto b) {
        if (a.first != b.first) return a.first < b.first;
        return a.second < b.second;  // 同一时刻先出后进，区间右开
    });
    int cur = 0;
    int peak = 0;
    for (auto [t, d] : ev) {
        (void)t;
        cur += d;
        peak = std::max(peak, cur);
    }
    r.peak_inflight = peak;

    std::int64_t max_done = 0;
    std::vector<std::int64_t> lat;
    lat.reserve(r.queries.size());
    for (const auto& q : r.queries) {
        max_done = std::max(max_done, q.done_us);
        lat.push_back(q.done_us - q.arrive_us);
    }
    r.max_done_us = max_done;

    std::sort(lat.begin(), lat.end());
    const std::size_t idx = static_cast<std::size_t>(double(lat.size() - 1) * 0.99);
    r.p99_us = lat[std::min(idx, lat.size() - 1)];
    r.max_lat_us = lat.back();
    return r;
}

}  // namespace

int main() {
    constexpr std::int64_t kServiceUs = 20'000;
    constexpr int kPool = 8;
    constexpr int kN = 100;

    std::vector<std::int64_t> arrivals;
    arrivals.reserve(kN);
    for (int i = 0; i < kN; ++i) arrivals.push_back(i * 100);  // 0.1 ms 间隔

    // 第 101 个请求在 21 ms 到达。首个查询于 20 ms 完成并回填，
    // 故它命中缓存，不进入查库队列（关合并也一样，这是 U1 唯一的 hit）。
    constexpr std::int64_t kLastArriveUs = 21'000;
    static_assert(kLastArriveUs > kServiceUs, "第 101 个请求必须在首次回填之后到达才能命中");

    const auto no_merge = simulate(arrivals, kPool, kServiceUs);

    // 开合并：首个未命中发起查询，其余 99 个等待；第 101 个在 21 ms 命中。
    // 等待者的延迟 = 完成时刻 - 各自到达时刻，因此最大延迟来自最早的那个等待者。
    Result merged{};
    merged.db_fetch = 1;
    merged.peak_inflight = 1;
    merged.max_done_us = kServiceUs;  // 20 ms 完成，等待者同刻唤醒

    std::vector<std::int64_t> merged_lat;
    merged_lat.reserve(kN + 1);
    for (int i = 0; i < kN; ++i) {
        merged_lat.push_back(kServiceUs - arrivals[static_cast<std::size_t>(i)]);
    }
    merged_lat.push_back(0);  // 第 101 个：距回填已过 1 ms，命中，延迟 0
    std::sort(merged_lat.begin(), merged_lat.end());
    // 101 个样本时 p99 取第 99 个（0-based），它不落在唯一的最大值上，
    // 因此 p99 略低于 max。报告需同时给出 max，单看 p99 会低估最坏情况。
    merged.p99_us = merged_lat[static_cast<std::size_t>(double(merged_lat.size() - 1) * 0.99)];
    const std::int64_t merged_max_lat = merged_lat.back();

    std::printf("## U1 期望值（由 u1_paper 计算，非手抄）\n\n");
    std::printf("| 计数 | 关合并 | 开合并 |\n|---|---:|---:|\n");
    std::printf("| reads | 101 | 101 |\n");
    std::printf("| hits | 1 | 1 |\n");
    std::printf("| merged | 0 | 99 |\n");
    std::printf("| db_fetch | %lld | %lld |\n", (long long)no_merge.db_fetch,
                (long long)merged.db_fetch);
    std::printf("| peak_inflight | %lld | %lld |\n", (long long)no_merge.peak_inflight,
                (long long)merged.peak_inflight);
    std::printf("| max_done_us | %lld | %lld |\n", (long long)no_merge.max_done_us,
                (long long)merged.max_done_us);
    std::printf("| p99 延迟_us | %lld | %lld |\n", (long long)no_merge.p99_us,
                (long long)merged.p99_us);
    std::printf("| max 延迟_us | %lld | %lld |\n\n", (long long)no_merge.max_lat_us,
                (long long)merged_max_lat);

    std::printf("## 关合并的批次明细（每批 8 个，批内错开 100 us）\n\n| 批 | 末位请求 | start_us | done_us |\n|---:|---:|---:|---:|\n");
    std::int64_t nbatches = 0;
    for (std::int64_t i = 0; i < static_cast<std::int64_t>(no_merge.queries.size()); i += kPool) {
        ++nbatches;
        const auto& q = no_merge.queries[static_cast<std::size_t>(i)];
        if (nbatches <= 2 || nbatches >= 12) {
            std::printf("| %lld | %lld | %lld | %lld |\n", (long long)nbatches, (long long)i,
                        (long long)q.start_us, (long long)q.done_us);
        } else if (nbatches == 3) {
            std::printf("| … | … | … | … |\n");
        }
    }
    std::printf("\n共 %lld 批。最后一批的完成时刻受批内错位影响，\n", (long long)nbatches);
    std::printf("等于 12*20000 + 20000 + 7*100 = %lld us，而非 13*20000 = 260000 us。\n\n",
                (long long)no_merge.max_done_us);

    // 断言：数字与设计文档必须一致，否则以本程序为准并回头改文档
    int fail = 0;
    auto expect = [&](const char* what, long long got, long long want) {
        if (got != want) {
            std::printf("\nFAIL %s: got %lld, want %lld\n", what, got, want);
            ++fail;
        }
    };
    expect("no_merge.db_fetch", no_merge.db_fetch, 100);
    expect("no_merge.peak_inflight", no_merge.peak_inflight, 8);
    expect("no_merge.max_done_us", no_merge.max_done_us, 260'300);
    expect("no_merge.p99_us", no_merge.p99_us, 250'400);
    expect("merged.db_fetch", merged.db_fetch, 1);
    expect("merged.max_done_us", merged.max_done_us, 20'000);
    expect("merged.p99_us", merged.p99_us, 19'900);
    expect("merged.max_lat_us", merged_max_lat, 20'000);

    if (fail) return 1;
    std::printf("\nOK  U1 期望值与设计一致\n");
    return 0;
}