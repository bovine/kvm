cmake_minimum_required(VERSION 3.14)
include(FetchContent)
include(ExternalProject)

project(jknative LANGUAGES C CXX)

set(CMAKE_EXPORT_COMPILE_COMMANDS ON)

# Rockchip SDK paths
set(RK_SDK_BASE "/opt/jetkvm-native-buildkit")
set(RK_MEDIA_OUTPUT "${RK_SDK_BASE}/media/out")
set(RK_MEDIA_INCLUDE_PATH "${RK_MEDIA_OUTPUT}/include")
set(RK_APP_MEDIA_LIBS_PATH "${RK_MEDIA_OUTPUT}/lib")

# Headless build (no LCD/touch, e.g. AweSun Q1): cmake -DNO_UI=ON
# Can also be enabled with the environment variable JETKVM_NO_UI=1 (used by CI).
if(DEFINED ENV{JETKVM_NO_UI} AND NOT "$ENV{JETKVM_NO_UI}" STREQUAL "0")
    set(NO_UI ON CACHE BOOL "Build without the LVGL screen/touch UI" FORCE)
endif()
option(NO_UI "Build without the LVGL screen/touch UI" OFF)

set(LV_USE_KCONFIG ON CACHE BOOL "" FORCE)
set(LV_BUILD_DEFCONFIG_PATH ${CMAKE_CURRENT_SOURCE_DIR}/lvgl_defconfig CACHE PATH "" FORCE)

# # libgpiod

# ExternalProject_Add(libgpiod-project
#     URL https://mirrors.edge.kernel.org/pub/software/libs/libgpiod/libgpiod-2.2.tar.gz
#     URL_HASH SHA256=f89c2176250f1a9563265479eb8ad5f22a63f42db6a1f438effc570f0254d2f5
#     SOURCE_DIR ${CMAKE_CURRENT_SOURCE_DIR}/deps/libgpiod
#     BINARY_DIR ${CMAKE_CURRENT_BINARY_DIR}/deps/libgpiod
#     CONFIGURE_COMMAND ${CMAKE_COMMAND} -E env CPPFLAGS=-fPIC ${CMAKE_CURRENT_SOURCE_DIR}/deps/libgpiod/configure --enable-tools=no CC=${CMAKE_C_COMPILER} --host=${CMAKE_HOST_SYSTEM_PROCESSOR}
#     BUILD_COMMAND make && make install
#     BUILD_BYPRODUCTS ${CMAKE_CURRENT_BINARY_DIR}/deps/libgpiod/lib/libgpiod.a
# )


if(NOT NO_UI)
# Fetch LVGL from GitHub
FetchContent_Declare(
    lvgl
    GIT_REPOSITORY https://github.com/lvgl/lvgl.git
    GIT_TAG v9.3.0
    GIT_SHALLOW 1
    UPDATE_DISCONNECTED 1
    PATCH_COMMAND patch -p1 -f < ${CMAKE_CURRENT_SOURCE_DIR}/lvgl-minify.patch && cat ${CMAKE_CURRENT_SOURCE_DIR}/lvgl-minify.del | xargs rm -v
    )
FetchContent_MakeAvailable(lvgl)
endif()

# Get source files, excluding CMake generated files
file(GLOB_RECURSE sources CONFIGURE_DEPENDS "*.c" "ui/*.c")
list(FILTER sources EXCLUDE REGEX "CMakeFiles.*CompilerId.*\\.c$")
# Exclude main.c from library sources (it's used for the binary target)
list(FILTER sources EXCLUDE REGEX "main\\.c$")
if(NO_UI)
    list(FILTER sources EXCLUDE REGEX "/(screen|ui_index|lvgl_stub)\\.c$")
    list(FILTER sources EXCLUDE REGEX "/ui/")
else()
    list(FILTER sources EXCLUDE REGEX "(ui_stub|lvgl_stub)\\.c$")
endif()

add_library(jknative STATIC ${sources} ${CMAKE_CURRENT_SOURCE_DIR}/ctrl.h)

# Include directories
target_include_directories(jknative PRIVATE
    ${RK_MEDIA_INCLUDE_PATH}
    ${RK_MEDIA_INCLUDE_PATH}/libdrm
    ${CMAKE_CURRENT_SOURCE_DIR}
    ${CMAKE_CURRENT_SOURCE_DIR}/ui
    ${CMAKE_CURRENT_BINARY_DIR}/deps/libgpiod/include
)

# Set library search path
target_link_directories(jknative PRIVATE ${RK_APP_MEDIA_LIBS_PATH})
# target_link_directories(jknative PRIVATE ${CMAKE_CURRENT_BINARY_DIR}/deps/libgpiod/lib)

if(NO_UI)
    target_compile_definitions(jknative PRIVATE NO_UI=1)
    # empty liblvgl.a so cgo's "-llvgl" still resolves
    add_library(lvgl_placeholder STATIC ${CMAKE_CURRENT_SOURCE_DIR}/lvgl_stub.c)
    set_target_properties(lvgl_placeholder PROPERTIES OUTPUT_NAME lvgl)
    install(TARGETS lvgl_placeholder DESTINATION lib)
    # build_cgo.sh copies <install>/include; with LVGL that dir comes from LVGL's install
    # rules, so provide it ourselves (the Go side only needs ctrl.h).
    install(FILES ${CMAKE_CURRENT_SOURCE_DIR}/ctrl.h DESTINATION include)
else()
    target_link_libraries(jknative PRIVATE lvgl::lvgl)
endif()

target_link_libraries(jknative PRIVATE
    pthread
    rockit
    rockchip_mpp
    rga
    m
    # libgpiod
)

# Binary target using main.c as entry point
add_executable(jknative-bin ${CMAKE_CURRENT_SOURCE_DIR}/main.c)

# Link the binary to the library (if needed in the future)
target_link_libraries(jknative-bin PRIVATE
    jknative
    pthread
)

install(TARGETS jknative DESTINATION lib)
install(TARGETS jknative-bin DESTINATION bin)