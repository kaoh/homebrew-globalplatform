require "json"
require "open3"

class Globalplatform < Formula
  desc "C library + command-line for Open- / GlobalPlatform smart cards"
  homepage "https://kaoh.github.io/globalplatform/"
  url "https://github.com/kaoh/globalplatform.git", tag: "3.1.0", revision: "ef1481cff1fc05a40268654c79aeb79aa09df667"
  head "https://github.com/kaoh/globalplatform.git", branch: "master"

  bottle do
    root_url "https://github.com/kaoh/homebrew-globalplatform/releases/download/3.1.0"
    sha256 cellar: :any, arm64_tahoe:   "bca8e8843d7e6af4ab298f5b44fbf75fb1e3e8a08a21ccbbe42130fab7107e87"
    sha256 cellar: :any, arm64_sequoia: "267a748ceda6e6c8094aa24ed0b1fc750f65c2fb6b59f63dcb6759b6a9b67527"
    sha256 cellar: :any, x86_64_linux:  "052383eef4ec7ca93e541512a8671ce4fd09812895fc91db7d88e62c4a97bac8"
  end

  depends_on "cmake" => :build
  depends_on "cmocka" => :build
  depends_on "pandoc" => :build
  depends_on "pkgconf" => :build
  depends_on "openssl@3"

  on_linux do
    # Homebrew's OpenSSL bottle requires a newer glibc than Ubuntu 22.04.
    depends_on "glibc"
    # Homebrew Linux linkage checking now attributes libz to zlib-ng-compat.
    depends_on "zlib-ng-compat"
  end

  def install
    cmake_args = ["-DTESTING=ON", *std_cmake_args]
    if OS.linux?
      system_pkg_config = "/usr/bin/pkg-config"
      # Homebrew's build environment has no distribution pkg-config paths.
      # Use the host search path for PC/SC while retaining Homebrew's
      # PKG_CONFIG_PATH entries for formula dependencies.
      system_pkg_config_libdir = Utils.safe_popen_read(
        { "PKG_CONFIG_LIBDIR" => nil, "PKG_CONFIG_PATH" => nil },
        system_pkg_config, "--variable=pc_path", "pkg-config"
      ).strip
      ENV["PKG_CONFIG_LIBDIR"] = system_pkg_config_libdir
      homebrew_pkg_config_paths = ENV.fetch("PKG_CONFIG_PATH", "").split(File::PATH_SEPARATOR)
      ENV["PKG_CONFIG_PATH"] = homebrew_pkg_config_paths.grep_v(%r{(?:^|/)pcsc-lite(?:/|$)}).join(File::PATH_SEPARATOR)
      begin
        Utils.safe_popen_read(
          { "PKG_CONFIG_LIBDIR" => system_pkg_config_libdir },
          system_pkg_config, "--exists", "libpcsclite"
        )
      rescue ErrorDuringExecution
        odie "Install the distribution PC/SC development package, including libpcsclite.pc."
      end
      system_pcsc_library = Pathname.new(
        Utils.safe_popen_read(
          { "PKG_CONFIG_LIBDIR" => system_pkg_config_libdir },
          system_pkg_config, "--variable=libdir", "libpcsclite"
        ).strip,
      )/"libpcsclite.so"
      odie "The distribution PC/SC development library is missing." unless system_pcsc_library.exist?
      homebrew_glibc_lib = formula_opt_lib("glibc")
      inreplace "globalplatform/cmake_modules/FindPCSC.cmake",
                "PKG_CHECK_MODULES(PCSC libpcsclite)",
                "PKG_CHECK_MODULES(PCSC NO_CMAKE_PATH NO_CMAKE_ENVIRONMENT_PATH libpcsclite)"
      inreplace "globalplatform/cmake_modules/FindPCSC.cmake",
                "INCLUDE(FindPackageHandleStandardArgs)",
                "set(PCSC_LIBRARIES \"#{system_pcsc_library}\")\n\nINCLUDE(FindPackageHandleStandardArgs)"
      # GPShell overrides CMake's build RPATH. Keep Homebrew glibc ahead of
      # the system library directory needed for PC/SC in the CAP test.
      inreplace "gpshell/src/CMakeLists.txt",
                'BUILD_RPATH "${_gpshell_plugin_rpath}"',
                'BUILD_RPATH "${CMAKE_BUILD_RPATH};${_gpshell_plugin_rpath}"'
      ENV.append "CFLAGS", "-isystem/usr/include/PCSC"
      cmake_args << "-DCMAKE_BUILD_RPATH=#{homebrew_glibc_lib};#{HOMEBREW_PREFIX}/lib;#{system_pcsc_library.dirname}"
      cmake_args << "-DCMAKE_INSTALL_RPATH=#{homebrew_glibc_lib};#{HOMEBREW_PREFIX}/lib;" \
                    "#{system_pcsc_library.dirname}"
      cmake_args << "-DPKG_CONFIG_EXECUTABLE=#{system_pkg_config}"
    end

    system "cmake", "-S", ".", "-B", "build", *cmake_args
    system "cmake", "--build", "build"
    system "ctest", "--test-dir", "build", "--output-on-failure", "--no-tests=error"
    system "cmake", "--install", "build"

    if OS.linux?
      %w[gpshell gpshell3].each do |name|
        executable = bin/name
        libexec.install executable
        target = libexec/name
        executable.write <<~SH
          #!/bin/sh
          set -eu

          pcsc_library=""
          for candidate in "${PCSCLITE_LIBRARY:-}" \\
            /usr/lib/x86_64-linux-gnu/libpcsclite.so.1 \\
            /lib/x86_64-linux-gnu/libpcsclite.so.1 \\
            /usr/lib/aarch64-linux-gnu/libpcsclite.so.1 \\
            /lib/aarch64-linux-gnu/libpcsclite.so.1 \\
            /usr/lib64/libpcsclite.so.1 \\
            /lib64/libpcsclite.so.1 \\
            /usr/lib/libpcsclite.so.1 \\
            /lib/libpcsclite.so.1; do
            if [ -r "$candidate" ]; then
              pcsc_library="$candidate"
              break
            fi
          done

          if [ -z "$pcsc_library" ]; then
            echo "gpshell requires the distribution libpcsclite.so.1 library." >&2
            exit 127
          fi

          pcsc_library_dir="${pcsc_library%/*}"
          exec "#{HOMEBREW_PREFIX}/lib/ld.so" \\
            --library-path "#{homebrew_glibc_lib}:#{HOMEBREW_PREFIX}/lib:$pcsc_library_dir" \\
            "#{target}" "$@"
        SH
        executable.chmod 0755
      end
    else
      rpath = lib.to_s
      MachO::Tools.add_rpath (bin/"gpshell").to_s, rpath
      MachO::Tools.add_rpath (bin/"gpshell3").to_s, rpath
      MachO::Tools.add_rpath (lib/"libgppcscconnectionplugin.1.dylib").to_s, rpath

      targets = Dir[lib/"**/*.{dylib,so,bundle}", bin/"*"]
                .select { |path| File.file?(path) }
                .map { |path| Pathname(path).realpath.to_s }
                .uniq

      targets.each do |path|
        system "/usr/bin/codesign", "--force", "--sign", "-", path
      end
    end
  end

  def caveats
    return unless OS.linux?

    <<~EOS
      GPShell uses the distribution's PC/SC service and reader drivers on Linux.
      Do not link Homebrew's pcsc-lite while using this formula. If it was
      installed by an older formula version, run: brew unlink pcsc-lite

      On Debian/Ubuntu, install and enable the distribution service with:
        sudo apt install pcscd libpcsclite1 libccid
        sudo systemctl enable --now pcscd.socket

      Source builds also require libpcsclite-dev and pkg-config.
    EOS
  end

  test do
    client = { name: "brew-test", version: "1" }
    requests = [
      { jsonrpc: "2.0", id: 1, method: "initialize",
        params: { protocolVersion: "2025-11-25", capabilities: {}, clientInfo: client } },
      { jsonrpc: "2.0", method: "notifications/initialized" },
      { jsonrpc: "2.0", id: 2, method: "tools/list", params: {} },
    ]
    input = requests.map(&:to_json).join("\n") + "\n"
    output, errors, status = Open3.capture3((bin/"gpshell3").to_s, "--mcp", stdin_data: input)
    assert_predicate status, :success?, errors
    responses = output.lines.to_h do |line|
      reply = JSON.parse(line)
      [reply.fetch("id"), reply.fetch("result")]
    end
    assert_equal "gpshell3", responses.fetch(1).fetch("serverInfo").fetch("name")
    assert_includes responses.fetch(2).fetch("tools").map { |tool| tool.fetch("name") }, "gpshell3_list_apps"
  end
end
