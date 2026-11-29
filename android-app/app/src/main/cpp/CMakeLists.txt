cmake_minimum_required(VERSION 3.22.1)
project(whatstickers_node LANGUAGES CXX)

add_library(node SHARED IMPORTED)
set_target_properties(node PROPERTIES
    IMPORTED_LOCATION "${CMAKE_SOURCE_DIR}/../jniLibs/${ANDROID_ABI}/libnode.so")

add_library(whatstickers-node SHARED native-lib.cpp)
target_include_directories(whatstickers-node PRIVATE "${CMAKE_SOURCE_DIR}/node/include/node")
target_link_libraries(whatstickers-node PRIVATE node log android)
