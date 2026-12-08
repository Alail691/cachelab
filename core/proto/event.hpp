#pragma once

// 事件契约。所有模块共享此定义，改一次全仓重编。
// 单位：时间为整数微秒，大小为整数字节。字段名必须带单位后缀。

#include <cstdint>
#include <type_traits>

namespace cachelab {

// 事件类型闭集。新增类型必须同步更新 kEventTypeCount，
// 采集端与回放端的 switch 都会以它的完整性作为编译期约束。
enum class EventType : std::uint8_t {
    ReadArrive = 0,      // 请求到达服务入口
    CacheHit,            // 缓存直接命中，未等待
    CacheMiss,           // 缓存未命中
    DbReadStart,         // 拿到数据库连接，查询开始
    DbReadDone,          // 查询完成，携带 version 与 size_bytes
    CacheFill,           // 回填成功
    CacheFillSkipped,    // 版本校验发现更新的版本，丢弃回填
    MergedWaitStart,     // 加入他人查询的等待队列
    MergedWaitEnd,       // 等待结束（成功、失败或超时）
    WriteCommit,         // 改价事务提交
    CacheDel,            // 缓存删除
    ReadReturn,          // 请求返回客户端
    Error,               // 查询失败或超时
};

inline constexpr std::uint8_t kEventTypeCount = 13;

// 16 字节定长事件，SOA 溢写与 k 路归并的基本单位。
// 布局经静态断言锁定，改字段必须重新核算内存预算（见 docs/CacheLab-design-v2.md §7.1）。
//
// 字段容量约束：
//   key_id   32 位  支撑 SUS 场景 26 万 key，上限 42 亿
//   seq_lo   16 位  同一微秒内的序号，同一时刻不会超过 65536 个事件
//   chunk_id  8 位  最多 256 个分块，按 64 MiB/块计上限 16 GiB 轨迹
struct Event {
    std::int64_t  t_us;      //  0  虚拟/实际时间，微秒
    std::uint32_t key_id;    //  8  指向 key 池的稠密下标
    std::uint16_t seq_lo;    // 12  采集时的块内序号低 16 位
    std::uint8_t  type;      // 14  EventType
    std::uint8_t  chunk_id;  // 15  分块编号
};

static_assert(sizeof(Event) == 16, "Event 必须是 16 字节，内存预算依赖此假设");
static_assert(alignof(Event) == 8, "Event 对齐必须是 8");
static_assert(std::is_trivially_copyable_v<Event>, "Event 必须可平凡复制，才能走溢写");
static_assert(std::is_standard_layout_v<Event>, "Event 必须是标准布局");
static_assert(sizeof(EventType) == 1, "EventType 必须是 1 字节");
static_assert(static_cast<std::uint8_t>(EventType::Error) + 1 == kEventTypeCount,
              "kEventTypeCount 与枚举定义不同步");

// 派发优先级。数值小者先处理。
// 完成优先于过期、过期优先于到达：完成事件在物理上先于它引发的回填生效，
// 若到达优先，同一微秒的到达会看到"查询已完成但缓存未回填"的中间态，
// 该状态在真实服务里不存在（回填与完成在同一临界区内）。
// 此规则的实测不可复现部分由 boundary_divergence 计数单独暴露，见设计 §3.3。
enum class DispatchPrio : std::uint8_t {
    DbReadDone = 0,
    CacheFill = 0,
    Expire = 1,
    Arrive = 2,
};

constexpr DispatchPrio prio_of(EventType t) noexcept {
    switch (t) {
        case EventType::DbReadDone:
        case EventType::CacheFill:
        case EventType::CacheFillSkipped:
        case EventType::MergedWaitEnd:
        case EventType::Error:
            return DispatchPrio::DbReadDone;
        case EventType::CacheMiss:
        case EventType::MergedWaitStart:
        case EventType::DbReadStart:
        case EventType::ReadReturn:
        case EventType::WriteCommit:
        case EventType::CacheDel:
            return DispatchPrio::Arrive;
        case EventType::ReadArrive:
        case EventType::CacheHit:
            return DispatchPrio::Arrive;
    }
    return DispatchPrio::Arrive;
}

// 全序比较器：(t_us, prio, seq_lo)。等价于设计 §3.3 的三元组。
struct EventOrder {
    bool operator()(const Event& a, const Event& b) const noexcept {
        if (a.t_us != b.t_us) return a.t_us > b.t_us;          // 小根堆
        const auto pa = static_cast<std::uint8_t>(prio_of(static_cast<EventType>(a.type)));
        const auto pb = static_cast<std::uint8_t>(prio_of(static_cast<EventType>(b.type)));
        if (pa != pb) return pa > pb;
        return a.seq_lo > b.seq_lo;
    }
};

}  // namespace cachelab