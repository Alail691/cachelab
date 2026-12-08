cmake_minimum_required(VERSION 3.28)
project(cachelab LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)
set(CMAKE_EXPORT_COMPILE_COMMANDS ON)

if(NOT CMAKE_BUILD_TYPE AND NOT CMAKE_CONFIGURATION_TYPES)
  set(CMAKE_BUILD_TYPE Debug CACHE STRING "" FORCE)
endif()

option(CACHELAB_WITH_DEPS "链接 redis-plus-plus / mysql-connector / simdjson" ON)
option(CACHELAB_SANITIZE "开启 ASan+UBSan" OFF)

add_library(cachelab_warnings INTERFACE)
target_compile_options(cachelab_warnings INTERFACE
  $<$<CXX_COMPILER_ID:GNU,Clang>:-Wall -Wextra -Wpedantic -Wshadow -Wconversion>)

if(CACHELAB_SANITIZE)
  add_compile_options(-fsanitize=address,undefined -fno-omit-frame-pointer)
  add_link_options(-fsanitize=address,undefined)
endif()

# ---- core：只依赖标准库，任何机器都能编译，M0 阶段即可验证 ----
add_library(cachelab_core INTERFACE)
target_include_directories(cachelab_core INTERFACE ${CMAKE_CURRENT_SOURCE_DIR})
target_link_libraries(cachelab_core INTERFACE cachelab_warnings)

# ---- 外部依赖：缺 vcpkg 时自动跳过，保证 M0 不被工具链卡住 ----
if(CACHELAB_WITH_DEPS)
  find_package(redis-plus-plus CONFIG QUIET)
  find_package(unofficial-mysql-connector-cpp CONFIG QUIET)
  find_package(simdjson CONFIG QUIET)
  if(NOT redis-plus-plus_FOUND OR NOT simdjson_FOUND)
    message(WARNING
      "redis-plus-plus 或 simdjson 未找到，M1 起的 target 将不注册。"
      "先跑 vcpkg install --triplet x64-linux，或 -DCACHELAB_WITH_DEPS=OFF。")
    set(CACHELAB_DEPS_OK OFF)
  else()
    set(CACHELAB_DEPS_OK ON)
  endif()
endif()

enable_testing()

# ---- 契约测试：不依赖任何第三方库 ----
add_executable(test_contract tests/unit/test_contract.cpp)
target_link_libraries(test_contract PRIVATE cachelab_core)
add_test(NAME contract COMMAND test_contract)

# ---- U1 纸算表：把设计文档的数字变成可执行判据 ----
add_executable(u1_paper tests/unit/u1_paper.cpp)
target_link_libraries(u1_paper PRIVATE cachelab_core)
add_test(NAME u1_paper COMMAND u1_paper)

# 后续里程碑在此追加：
#   M1  server/, load/     需要 redis-plus-plus 与 mysql-connector
#   M2  replay/            需要 simdjson
#   M6  tests/golden/      确定性 digest 比对