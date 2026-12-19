cmake_minimum_required(VERSION 3.18.1)
project(chuni_android_audio LANGUAGES CXX)

add_library(
    chuni_android_audio
    SHARED
    chuni_android_audio_mixer.cpp
)

target_compile_features(chuni_android_audio PRIVATE cxx_std_17)
target_compile_options(chuni_android_audio PRIVATE
    -O3
    -Wall
    -Wextra
    -fvisibility=hidden
)

find_library(log-lib log)
find_library(dl-lib dl)

target_link_libraries(
    chuni_android_audio
    ${log-lib}
    ${dl-lib}
)
