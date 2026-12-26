set(ICEORYX2_UPSTREAM_VERSION "0.10.1")

vcpkg_from_github(
  OUT_SOURCE_PATH
  SOURCE_PATH
  REPO
  eclipse-iceoryx/iceoryx2
  REF
  "v${ICEORYX2_UPSTREAM_VERSION}"
  SHA512
  c96ef6321a9c8e496ce1d6378a0e154b3f39265b2a2904b8c0440cd4146e2bbf59af5bf41ff7698565ed3b11499f0215c3945577f5e31352964012c4a612770c
  HEAD_REF
  main)

find_program(CARGO cargo REQUIRED)
find_program(RUSTC rustc REQUIRED)

vcpkg_execute_required_process(
  COMMAND
  "${RUSTC}"
  --version
  WORKING_DIRECTORY
  "${SOURCE_PATH}"
  LOGNAME
  rustc-version
  OUTPUT_VARIABLE
  RUSTC_VERSION_OUTPUT
  OUTPUT_STRIP_TRAILING_WHITESPACE)

if(NOT RUSTC_VERSION_OUTPUT MATCHES "rustc ([0-9]+)\\.([0-9]+)\\.([0-9]+)")
  message(
    FATAL_ERROR "Unable to parse rustc version from: ${RUSTC_VERSION_OUTPUT}")
endif()

set(RUSTC_VERSION "${CMAKE_MATCH_1}.${CMAKE_MATCH_2}.${CMAKE_MATCH_3}")
if(RUSTC_VERSION VERSION_LESS "1.85.0")
  message(
    FATAL_ERROR "iceoryx2 requires rustc >= 1.85.0; found ${RUSTC_VERSION}")
endif()

if(VCPKG_TARGET_ARCHITECTURE STREQUAL "x64")
  set(RUST_TARGET "x86_64-unknown-linux-gnu")
elseif(VCPKG_TARGET_ARCHITECTURE STREQUAL "arm64")
  set(RUST_TARGET "aarch64-unknown-linux-gnu")
else()
  message(
    FATAL_ERROR
      "Unsupported iceoryx2 target architecture: ${VCPKG_TARGET_ARCHITECTURE}")
endif()

vcpkg_execute_required_process(
  COMMAND
  "${RUSTC}"
  --print
  target-libdir
  --target
  "${RUST_TARGET}"
  WORKING_DIRECTORY
  "${SOURCE_PATH}"
  LOGNAME
  rustc-target-libdir
  OUTPUT_VARIABLE
  RUST_TARGET_LIBDIR
  OUTPUT_STRIP_TRAILING_WHITESPACE)

file(GLOB RUST_TARGET_LIBSTD "${RUST_TARGET_LIBDIR}/libstd-*.rlib")
if(NOT RUST_TARGET_LIBSTD)
  message(
    FATAL_ERROR "Rust standard library for ${RUST_TARGET} is not installed. "
                "Install it with: rustup target add ${RUST_TARGET}")
endif()

# Start with fresh Cargo outputs so a previous layout cannot supply stale headers.
set(CARGO_TARGET_DIR "${CURRENT_BUILDTREES_DIR}/cargo-target-${TARGET_TRIPLET}")
file(REMOVE_RECURSE "${CARGO_TARGET_DIR}")
set(CARGO_ENV "CARGO_TARGET_DIR=${CARGO_TARGET_DIR}")

# Let vcpkg's selected toolchain, not a hard-coded triplet name, provide the
# cross compiler.  This keeps the port usable with the standard x64-linux and
# arm64-linux triplets as well as board-specific standard triplets.
vcpkg_cmake_get_vars(cmake_vars_file)
include("${cmake_vars_file}")

if(VCPKG_TARGET_ARCHITECTURE STREQUAL "arm64")
  set(ICEORYX2_C_COMPILER "${VCPKG_DETECTED_CMAKE_C_COMPILER}")
  if(NOT ICEORYX2_C_COMPILER)
    message(
      FATAL_ERROR
        "The selected triplet did not provide a C compiler. Configure a standard "
        "arm64-linux triplet with the board/toolchain C and C++ compilers.")
  endif()

  list(
    APPEND
    CARGO_ENV
    "CARGO_TARGET_AARCH64_UNKNOWN_LINUX_GNU_LINKER=${ICEORYX2_C_COMPILER}"
    "CC_aarch64_unknown_linux_gnu=${ICEORYX2_C_COMPILER}")
  if(VCPKG_DETECTED_CMAKE_AR)
    list(APPEND CARGO_ENV
         "AR_aarch64_unknown_linux_gnu=${VCPKG_DETECTED_CMAKE_AR}")
  endif()

  execute_process(
    COMMAND "${ICEORYX2_C_COMPILER}" --print-sysroot
    OUTPUT_VARIABLE ICEORYX2_SYSROOT
    OUTPUT_STRIP_TRAILING_WHITESPACE
    ERROR_QUIET
    RESULT_VARIABLE ICEORYX2_SYSROOT_RESULT)
  if(ICEORYX2_SYSROOT_RESULT EQUAL 0 AND ICEORYX2_SYSROOT)
    list(
      APPEND
      CARGO_ENV
      "BINDGEN_EXTRA_CLANG_ARGS_aarch64_unknown_linux_gnu=--target=${RUST_TARGET} --sysroot=${ICEORYX2_SYSROOT} -I${ICEORYX2_SYSROOT}/usr/include"
    )
  endif()
endif()

vcpkg_execute_required_process(
  COMMAND
  "${CMAKE_COMMAND}"
  -E
  env
  ${CARGO_ENV}
  "${CARGO}"
  build
  --release
  --locked
  --package
  iceoryx2-ffi-c
  --target
  "${RUST_TARGET}"
  WORKING_DIRECTORY
  "${SOURCE_PATH}"
  LOGNAME
  cargo-build-${TARGET_TRIPLET})

set(RUST_BUILD_ARTIFACT_PATH "${CARGO_TARGET_DIR}/${RUST_TARGET}/release")

# iceoryx2 0.8.1 derives its header output by walking up three levels from
# OUT_DIR. Cargo 1.100 adds a directory level, so the headers land under
# release/build while CMake still looks beside the Rust library.
set(ICEORYX2_BINDINGS_DIR
    "${RUST_BUILD_ARTIFACT_PATH}/iceoryx2-ffi-c-cbindgen")
set(ICEORYX2_BUILD_BINDINGS_DIR
    "${RUST_BUILD_ARTIFACT_PATH}/build/iceoryx2-ffi-c-cbindgen")
set(ICEORYX2_BINDINGS_HEADER "include/iox2/iceoryx2.h")
if(EXISTS "${ICEORYX2_BUILD_BINDINGS_DIR}/${ICEORYX2_BINDINGS_HEADER}")
  file(COPY "${ICEORYX2_BUILD_BINDINGS_DIR}/include"
       DESTINATION "${ICEORYX2_BINDINGS_DIR}")
endif()

vcpkg_cmake_configure(
  SOURCE_PATH
  "${SOURCE_PATH}"
  OPTIONS
  -DBUILD_CXX=ON
  -DBUILD_TESTING=OFF
  -DBUILD_EXAMPLES=OFF
  -DRUST_BUILD_ARTIFACT_PATH=${RUST_BUILD_ARTIFACT_PATH})

vcpkg_cmake_install()

vcpkg_cmake_config_fixup(
  PACKAGE_NAME iceoryx2-cmake-modules CONFIG_PATH
  lib/cmake/iceoryx2-cmake-modules DO_NOT_DELETE_PARENT_CONFIG_PATH)
vcpkg_cmake_config_fixup(PACKAGE_NAME iceoryx2-c CONFIG_PATH
                         lib/cmake/iceoryx2-c DO_NOT_DELETE_PARENT_CONFIG_PATH)
vcpkg_cmake_config_fixup(
  PACKAGE_NAME iceoryx2-bb-cxx CONFIG_PATH lib/cmake/iceoryx2-bb-cxx
  DO_NOT_DELETE_PARENT_CONFIG_PATH)
vcpkg_cmake_config_fixup(PACKAGE_NAME iceoryx2-cxx CONFIG_PATH
                         lib/cmake/iceoryx2-cxx)

set(ICEORYX2_VERSIONED_INCLUDE_DIR
    "${CURRENT_PACKAGES_DIR}/include/iceoryx2/v${ICEORYX2_UPSTREAM_VERSION}")
set(ICEORYX2_PUBLIC_INCLUDE_DIR "${CURRENT_PACKAGES_DIR}/include/iceoryx2")
if(EXISTS "${ICEORYX2_VERSIONED_INCLUDE_DIR}")
  file(
    GLOB ICEORYX2_VERSIONED_INCLUDE_CONTENTS
    LIST_DIRECTORIES true
    "${ICEORYX2_VERSIONED_INCLUDE_DIR}/*")
  if(ICEORYX2_VERSIONED_INCLUDE_CONTENTS)
    file(COPY ${ICEORYX2_VERSIONED_INCLUDE_CONTENTS}
         DESTINATION "${ICEORYX2_PUBLIC_INCLUDE_DIR}")
  endif()
  file(REMOVE_RECURSE "${ICEORYX2_VERSIONED_INCLUDE_DIR}")
endif()

file(
  GLOB
  ICEORYX2_TARGET_FILES
  "${CURRENT_PACKAGES_DIR}/share/iceoryx2-c/*Targets.cmake"
  "${CURRENT_PACKAGES_DIR}/share/iceoryx2-bb-cxx/*Targets.cmake"
  "${CURRENT_PACKAGES_DIR}/share/iceoryx2-cxx/*Targets.cmake")
foreach(ICEORYX2_TARGET_FILE IN LISTS ICEORYX2_TARGET_FILES)
  file(READ "${ICEORYX2_TARGET_FILE}" ICEORYX2_TARGET_CONTENTS)
  string(REPLACE "/include/iceoryx2/v${ICEORYX2_UPSTREAM_VERSION}"
                 "/include;\${_IMPORT_PREFIX}/include/iceoryx2"
                 ICEORYX2_TARGET_CONTENTS "${ICEORYX2_TARGET_CONTENTS}")
  file(WRITE "${ICEORYX2_TARGET_FILE}" "${ICEORYX2_TARGET_CONTENTS}")
endforeach()

file(REMOVE_RECURSE "${CURRENT_PACKAGES_DIR}/debug/include"
     "${CURRENT_PACKAGES_DIR}/debug/share")

file(MAKE_DIRECTORY "${CURRENT_PACKAGES_DIR}/share/${PORT}")
file(WRITE "${CURRENT_PACKAGES_DIR}/share/${PORT}/copyright"
     "Apache-2.0 license:\n\n")
file(READ "${SOURCE_PATH}/LICENSE-APACHE" ICEORYX2_LICENSE_APACHE)
file(APPEND "${CURRENT_PACKAGES_DIR}/share/${PORT}/copyright"
     "${ICEORYX2_LICENSE_APACHE}\n\nMIT license:\n\n")
file(READ "${SOURCE_PATH}/LICENSE-MIT" ICEORYX2_LICENSE_MIT)
file(APPEND "${CURRENT_PACKAGES_DIR}/share/${PORT}/copyright"
     "${ICEORYX2_LICENSE_MIT}\n\nNOTICE:\n\n")
file(READ "${SOURCE_PATH}/NOTICE.md" ICEORYX2_NOTICE)
file(APPEND "${CURRENT_PACKAGES_DIR}/share/${PORT}/copyright"
     "${ICEORYX2_NOTICE}\n")

file(INSTALL "${CURRENT_PORT_DIR}/usage"
     DESTINATION "${CURRENT_PACKAGES_DIR}/share/${PORT}")
