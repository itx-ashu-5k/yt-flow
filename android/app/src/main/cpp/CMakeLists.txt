cmake_minimum_required(VERSION 3.18.1)

project(ytflow_lame LANGUAGES C CXX)

set(CMAKE_C_FLAGS "${CMAKE_C_FLAGS} -Os -fPIC")
set(CMAKE_CXX_FLAGS "${CMAKE_CXX_FLAGS} -Os -std=c++17 -fexceptions -fPIC")

set(LAME_DIR "${CMAKE_CURRENT_SOURCE_DIR}/lame")

set(LIBMP3LAME_SOURCES
    "${LAME_DIR}/libmp3lame/VbrTag.c"
    "${LAME_DIR}/libmp3lame/bitstream.c"
    "${LAME_DIR}/libmp3lame/encoder.c"
    "${LAME_DIR}/libmp3lame/fft.c"
    "${LAME_DIR}/libmp3lame/gain_analysis.c"
    "${LAME_DIR}/libmp3lame/id3tag.c"
    "${LAME_DIR}/libmp3lame/lame.c"
    "${LAME_DIR}/libmp3lame/newmdct.c"
    "${LAME_DIR}/libmp3lame/presets.c"
    "${LAME_DIR}/libmp3lame/psymodel.c"
    "${LAME_DIR}/libmp3lame/quantize.c"
    "${LAME_DIR}/libmp3lame/quantize_pvt.c"
    "${LAME_DIR}/libmp3lame/reservoir.c"
    "${LAME_DIR}/libmp3lame/set_get.c"
    "${LAME_DIR}/libmp3lame/tables.c"
    "${LAME_DIR}/libmp3lame/takehiro.c"
    "${LAME_DIR}/libmp3lame/util.c"
    "${LAME_DIR}/libmp3lame/vbrquantize.c"
    "${LAME_DIR}/libmp3lame/version.c"
)

add_library(
    ytflow_lame
    SHARED
    ${LIBMP3LAME_SOURCES}
    "${CMAKE_CURRENT_SOURCE_DIR}/ytflow_lame_jni.cpp"
)

target_include_directories(ytflow_lame PRIVATE
    "${CMAKE_CURRENT_SOURCE_DIR}"
    "${LAME_DIR}/include"
    "${LAME_DIR}/libmp3lame"
)

target_compile_definitions(ytflow_lame PRIVATE
    HAVE_CONFIG_H
    STDC_HEADERS
)

find_library(log-lib log)

target_link_libraries(ytflow_lame
    ${log-lib}
    m
)
