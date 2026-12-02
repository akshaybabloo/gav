# use PowerShell instead of sh:
[windows]
set shell := ["pwsh.exe", "-c"]

build_dir := env("GAV_BUILD_DIR", "build-cli")
build_type := env("GAV_BUILD_TYPE", "Debug")
vcpkg_root := env("VCPKG_ROOT", home_directory() / "vcpkg")
qt_root := env("QT_ROOT", home_directory() / "Qt" / "6.12.0" / if os() == "windows" { "msvc2022_64" } else if os() == "macos" { "macos" } else { "gcc_64" })
qt_toolchain := qt_root / "lib" / "cmake" / "Qt6" / "qt.toolchain.cmake"
chainload := if path_exists(qt_toolchain) == "true" { quote("-DVCPKG_CHAINLOAD_TOOLCHAIN_FILE=" + qt_toolchain) } else { "" }
chainload_note := if chainload == "" { "cmake -E echo " + quote("warning: " + qt_toolchain + " not found, configuring without the Qt toolchain file (set QT_ROOT to your Qt install)") } else { "cmake -E true" }
exe := if os() == "windows" { ".exe" } else { "" }
configure_if_needed := if path_exists(build_dir / "CMakeCache.txt") == "true" { "cmake -E true" } else { "just configure" }

default: (help)

# Print this help message
@help:
    echo "run 'just list' to list targets"
    echo "more information can be found at  at http://just.systems/"
    just list

# List the recipes and descriptions
list:
    @just --list

# Configure the build directory (GAV_BUILD_DIR, GAV_BUILD_TYPE, VCPKG_ROOT and QT_ROOT override the defaults)
configure:
    @{{ chainload_note }}
    cmake -S . -B {{ quote(build_dir) }} -G Ninja -DCMAKE_BUILD_TYPE={{ build_type }} \
            {{ quote("-DCMAKE_TOOLCHAIN_FILE=" + vcpkg_root / "scripts" / "buildsystems" / "vcpkg.cmake") }} \
            {{ chainload }} \
            {{ quote("-DCMAKE_PREFIX_PATH=" + qt_root) }}

# Build the gav application
build:
    @{{ configure_if_needed }}
    ninja -C {{ quote(build_dir) }} appgav

# Build and run the unit tests; extra arguments go to ctest, e.g. `just test -R ShuffleOrder`
test *args:
    @{{ configure_if_needed }}
    ninja -C {{ quote(build_dir) }} gav_tests
    ctest --test-dir {{ quote(build_dir) }} --output-on-failure {{ args }}

# Build and run gav; extra arguments go to gav, e.g. `just run --verbose video.mkv`
run *args: build
    {{ if os() == "windows" { "& " } else { "" } }}{{ quote(build_dir / "gav" + exe) }} {{ args }}

# Format the C++ and QML sources in place
format:
    @{{ configure_if_needed }}
    ninja -C {{ quote(build_dir) }} format

# Format the C++ sources in place
format-cpp:
    @{{ configure_if_needed }}
    ninja -C {{ quote(build_dir) }} format-cpp

# Format the QML sources in place
format-qml:
    @{{ configure_if_needed }}
    ninja -C {{ quote(build_dir) }} format-qml

# Report the files `just format` would change, without changing them
format-check:
    @{{ configure_if_needed }}
    ninja -C {{ quote(build_dir) }} format-check

# Build, then run clang-tidy and qmllint and check the suppression markers
lint:
    @{{ configure_if_needed }}
    ninja -C {{ quote(build_dir) }} lint

# Build, then run clang-tidy over the C++ sources
lint-cpp:
    @{{ configure_if_needed }}
    ninja -C {{ quote(build_dir) }} lint-cpp

# Build, then run qmllint over the QML module
lint-qml:
    @{{ configure_if_needed }}
    ninja -C {{ quote(build_dir) }} lint-qml

# Remove the build directory
clean:
    cmake -E rm -rf {{ quote(build_dir) }}
