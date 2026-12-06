cmake_minimum_required(VERSION 3.25)

# Static CRT. Must be set before project() so the default property is applied.
set(CMAKE_MSVC_RUNTIME_LIBRARY "MultiThreaded$<$<CONFIG:Debug>:Debug>")

file(READ "${CMAKE_CURRENT_SOURCE_DIR}/src/version.h" MEMTREE_VERSION_HEADER)
if(NOT MEMTREE_VERSION_HEADER MATCHES "#[ \t]*define[ \t]+MEMTREE_VERSION_STRING[ \t]+\"([0-9]+\\.[0-9]+\\.[0-9]+)\"")
    message(FATAL_ERROR "src/version.h is missing MEMTREE_VERSION_STRING")
endif()
set(MEMTREE_VERSION "${CMAKE_MATCH_1}")

project(memtree VERSION ${MEMTREE_VERSION} LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)

add_executable(memtree WIN32
    src/main.cpp
    src/app.cpp
    src/tray.cpp
    src/treemap_window.cpp
    src/sampler.cpp
    src/process_collector.cpp
    src/grouping.cpp
    src/squarify.cpp
    src/history.cpp
    src/format.cpp
    src/privilege.cpp
    src/autostart.cpp
    src/window_chrome.cpp
    src/process_list.cpp
    src/inspector.cpp
    src/settings_window.cpp
    src/settings.cpp
    src/treemap_style.cpp
    src/watch_disc.cpp
    src/glyphs.cpp
    src/update_check.cpp
    src/update_notice.cpp
    src/log.cpp
    src/ipc.cpp
    src/json_write.cpp
    src/history_codec.cpp
    src/groups_codec.cpp
    src/groups_store.cpp
    src/cli_contract.cpp
    src/mcp.cpp
    src/cli_adapt.cpp
    src/series_analysis.cpp
    res/memtree.rc
)

target_include_directories(memtree PRIVATE
    "${CMAKE_CURRENT_SOURCE_DIR}/src"
    "${CMAKE_CURRENT_SOURCE_DIR}/res"
)

target_compile_definitions(memtree PRIVATE
    UNICODE
    _UNICODE
    WIN32_LEAN_AND_MEAN
    NOMINMAX
    WINVER=0x0A00
    _WIN32_WINNT=0x0A00
    NTDDI_VERSION=0x0A00000D
    _WIN32_IE=0x0A00
)

target_compile_options(memtree PRIVATE
    /W4
    /permissive-
    /utf-8
    /EHsc
    /external:W0
    /external:anglebrackets
)

# The manifest lives in the resource script. A second linker manifest collides with it.
target_link_options(memtree PRIVATE
    "/ENTRY:wWinMainCRTStartup"
    "/MANIFEST:NO"
    "/SUBSYSTEM:WINDOWS"
)

target_link_libraries(memtree PRIVATE
    d2d1
    dwrite
    dwmapi
    psapi
    version
    shell32
    comctl32
    ole32
    oleaut32
    advapi32
    taskschd
    uxtheme
    gdi32
    user32
    winhttp
    windowscodecs
)

# Ninja is single-config; the executable is windows/build/memtree.exe.
set_target_properties(memtree PROPERTIES OUTPUT_NAME "memtree")
