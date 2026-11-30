cmake_minimum_required(VERSION 3.20)
project(tpengine CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

add_subdirectory(${LIBTORRENT_DIR} libtorrent)

add_library(tpengine STATIC tpengine.cpp)
target_link_libraries(tpengine PUBLIC torrent-rasterbar)

# For the streaming check on the build machine.
if(SEEDER_SOURCE)
    add_executable(seeder ${SEEDER_SOURCE})
    target_link_libraries(seeder PRIVATE torrent-rasterbar "-framework CoreFoundation"
                          "-framework SystemConfiguration")
endif()
