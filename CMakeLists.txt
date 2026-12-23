cmake_minimum_required(VERSION 3.25)

# Mikan: JIT-less 3DS emulator for iOS.
# Configure with Xcode (CI does this):
#   cmake -S . -B build -G Xcode \
#     -DCMAKE_SYSTEM_NAME=iOS -DIOS=ON \
#     -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=17.0
#   cmake --build build --config Release
project(Mikan LANGUAGES C CXX OBJC OBJCXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

if(NOT EXISTS "${CMAKE_CURRENT_SOURCE_DIR}/ThirdParty/Azahar/CMakeLists.txt")
    message(FATAL_ERROR
        "Azahar core not fetched. Run: sh ./scripts/fetch-azahar.sh")
endif()

# --- Core configuration: no JIT anywhere, no bundled keys, no extras. ---
set(ENABLE_BUILTIN_KEYBLOB OFF CACHE BOOL "" FORCE)
set(ENABLE_QT OFF CACHE BOOL "" FORCE)
set(ENABLE_SDL2 OFF CACHE BOOL "" FORCE)
set(ENABLE_LIBRETRO OFF CACHE BOOL "" FORCE)
set(ENABLE_WEB_SERVICE OFF CACHE BOOL "" FORCE)
set(ENABLE_SCRIPTING OFF CACHE BOOL "" FORCE)
set(ENABLE_GDBSTUB OFF CACHE BOOL "" FORCE)
set(ENABLE_OPENAL OFF CACHE BOOL "" FORCE)
set(ENABLE_CUBEB OFF CACHE BOOL "" FORCE)
set(ENABLE_LIBUSB OFF CACHE BOOL "" FORCE)
set(ENABLE_FFMPEG OFF CACHE BOOL "" FORCE)
set(ENABLE_TESTS OFF CACHE BOOL "" FORCE)
set(ENABLE_ROOM ON CACHE BOOL "" FORCE)
set(ENABLE_ROOM_STANDALONE OFF CACHE BOOL "" FORCE)
set(ENABLE_VULKAN ON CACHE BOOL "" FORCE)
set(ENABLE_OPENGL OFF CACHE BOOL "" FORCE)
set(ENABLE_SOFTWARE_RENDERER OFF CACHE BOOL "" FORCE)
set(CITRA_USE_PRECOMPILED_HEADERS OFF CACHE BOOL "" FORCE)
# LTO defeats ccache and slows CI linking; revisit for release builds.
set(ENABLE_LTO OFF CACHE BOOL "" FORCE)
set(CITRA_WARNINGS_AS_ERRORS OFF CACHE BOOL "" FORCE)

# Azahar's video_core links tsl::robin_map. Upstream falls back to the copy
# bundled with dynarmic, which Mikan excludes (no JIT), so provide the
# header-only library here instead.
find_package(tsl-robin-map QUIET)
if(NOT TARGET tsl::robin_map)
    include(FetchContent)
    set(TSL_ROBIN_MAP_BUILD_TESTS OFF CACHE BOOL "" FORCE)
    FetchContent_Declare(tsl-robin-map
        GIT_REPOSITORY https://github.com/Tessil/robin-map.git
        GIT_TAG v1.4.0)
    FetchContent_MakeAvailable(tsl-robin-map)
endif()

add_subdirectory(ThirdParty/Azahar)

# --- App ---
file(GLOB MIKAN_SOURCES
    Mikan/*.m
    Mikan/*.mm
    Bridge/*.cpp
    Bridge/*.mm
)
file(GLOB MIKAN_ICONS Resources/Icon-*.png)
file(GLOB MIKAN_LOCALIZATIONS Resources/*.lproj/*.strings)

# License texts of the linked third-party dependencies, collected
# from the pinned Azahar tree (and build-time downloads) so the app
# bundle carries them; shown on the Licenses screen.
set(MIKAN_THIRD_PARTY_LICENSES "${CMAKE_BINARY_DIR}/ThirdPartyLicenses.txt")
add_custom_command(
    OUTPUT "${MIKAN_THIRD_PARTY_LICENSES}"
    COMMAND sh "${CMAKE_CURRENT_SOURCE_DIR}/scripts/collect-licenses.sh"
            "${MIKAN_THIRD_PARTY_LICENSES}" "${CMAKE_BINARY_DIR}"
    DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/scripts/collect-licenses.sh"
            "${CMAKE_CURRENT_SOURCE_DIR}/scripts/fetch-azahar.sh"
            "${CMAKE_CURRENT_SOURCE_DIR}/scripts/fetch-cores.sh"
            "${CMAKE_CURRENT_SOURCE_DIR}/scripts/build-cores.sh"
            "${CMAKE_CURRENT_SOURCE_DIR}/THIRD_PARTY_NOTICES.md"
            "${CMAKE_CURRENT_SOURCE_DIR}/licenses/azahar-externals/nlohmann-json-LICENSE.MIT"
            "${CMAKE_CURRENT_SOURCE_DIR}/licenses/azahar-externals/cpp-httplib-LICENSE"
    COMMENT "Collecting third-party license texts"
    VERBATIM)

add_executable(Mikan MACOSX_BUNDLE
    ${MIKAN_SOURCES}
    ${MIKAN_ICONS}
    Resources/Info.plist
    Resources/PrivacyInfo.xcprivacy
    LICENSE
    THIRD_PARTY_NOTICES.md
    "${MIKAN_THIRD_PARTY_LICENSES}"
    ${MIKAN_LOCALIZATIONS}
)
set_source_files_properties(${MIKAN_ICONS} PROPERTIES
    MACOSX_PACKAGE_LOCATION Resources)
set_source_files_properties(Resources/PrivacyInfo.xcprivacy PROPERTIES
    MACOSX_PACKAGE_LOCATION Resources)
set_source_files_properties(LICENSE THIRD_PARTY_NOTICES.md
    "${MIKAN_THIRD_PARTY_LICENSES}" PROPERTIES
    MACOSX_PACKAGE_LOCATION Resources)
foreach(_strings ${MIKAN_LOCALIZATIONS})
    get_filename_component(_lproj_dir ${_strings} DIRECTORY)
    get_filename_component(_lproj_name ${_lproj_dir} NAME)
    set_source_files_properties(${_strings} PROPERTIES
        MACOSX_PACKAGE_LOCATION Resources/${_lproj_name})
endforeach()

target_compile_definitions(Mikan PRIVATE ENABLE_VULKAN ENABLE_ROOM)
target_include_directories(Mikan PRIVATE
    Mikan
    Bridge
    ThirdParty/Azahar/src
)
target_compile_options(Mikan PRIVATE
    $<$<COMPILE_LANGUAGE:OBJC>:-fobjc-arc>
    $<$<COMPILE_LANGUAGE:OBJCXX>:-fobjc-arc>
)

# MoltenVK is downloaded by Azahar's CMake into the build tree.
set(MOLTENVK_LIBRARY
    "${CMAKE_BINARY_DIR}/externals/MoltenVK/MoltenVK/static/MoltenVK.xcframework/ios-arm64/libMoltenVK.a")

target_link_libraries(Mikan PRIVATE
    citra_core
    video_core
    audio_core
    input_common
    network
    citra_common
    ${MOLTENVK_LIBRARY}
    z
    "-framework UIKit"
    "-framework Foundation"
    "-framework GameController"
    "-framework AVFoundation"
    "-framework AudioToolbox"
    "-framework CoreAudio"
    "-framework CoreMotion"
    "-framework Metal"
    "-framework QuartzCore"
    "-framework CoreGraphics"
    "-framework IOSurface"
    "-framework UniformTypeIdentifiers"
    "-framework ReplayKit"
    "-framework PhotosUI"
    "-framework CoreMedia"
    "-framework CoreVideo"
    "-framework Security"
    "-framework SystemConfiguration"
    "-framework OpenGLES"
)

target_link_options(Mikan PRIVATE "LINKER:-force_load,${MOLTENVK_LIBRARY}")
# Core dlopen()s libvulkan and dlsym()s vkGetInstanceProcAddr; with static
# MoltenVK it falls back to RTLD_DEFAULT, which only finds exported symbols.
target_link_options(Mikan PRIVATE "LINKER:-exported_symbol,_vkGetInstanceProcAddr")

set_target_properties(Mikan PROPERTIES
    MACOSX_BUNDLE_INFO_PLIST "${CMAKE_CURRENT_SOURCE_DIR}/Resources/Info.plist"
    XCODE_ATTRIBUTE_PRODUCT_BUNDLE_IDENTIFIER "com.yuki1018.mikan"
    XCODE_ATTRIBUTE_TARGETED_DEVICE_FAMILY "1,2"
    XCODE_ATTRIBUTE_IPHONEOS_DEPLOYMENT_TARGET "17.0"
    XCODE_ATTRIBUTE_CODE_SIGNING_ALLOWED "NO"
    XCODE_ATTRIBUTE_CODE_SIGNING_REQUIRED "NO"
    # iCloud sync (MKCloudSync). Inert in the unsigned CI build
    # (signing disabled above); a signed build additionally needs a
    # provisioning profile with the iCloud capability for container
    # iCloud.com.yuki1018.mikan. Without it the app runs normally
    # and sync reports Unavailable.
    XCODE_ATTRIBUTE_CODE_SIGN_ENTITLEMENTS
        "${CMAKE_CURRENT_SOURCE_DIR}/Resources/Mikan.entitlements"
)

# Embedded libretro core frameworks (GB/GBC/GBA/NES/SNES stage 1), built
# by scripts/build-cores.sh before configure. Copied into the bundle's
# Frameworks directory and dlopen'ed by MKLibretroSession at runtime.
if(EXISTS "${CMAKE_CURRENT_SOURCE_DIR}/Frameworks")
    add_custom_command(TARGET Mikan POST_BUILD
        COMMAND ${CMAKE_COMMAND} -E copy_directory
            "${CMAKE_CURRENT_SOURCE_DIR}/Frameworks"
            "$<TARGET_BUNDLE_DIR:Mikan>/Frameworks"
        COMMENT "Embedding libretro core frameworks")
endif()
