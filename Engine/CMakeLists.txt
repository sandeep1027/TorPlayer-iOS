cmake_minimum_required(VERSION 3.20)
project(tpengine CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

add_subdirectory(${LIBTORRENT_DIR} libtorrent)

add_library(tpengine STATIC tpengine.cpp)
target_link_libraries(tpengine PUBLIC torrent-rasterbar)
