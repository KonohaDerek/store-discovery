FROM mcr.microsoft.com/devcontainers/dotnet:10.0-noble@sha256:ee465314bed09435fa73562cb9339128ab026e655bddec82f1680b81672907ba

# The base image carries the .NET SDK for backend/. The layers below add the
# mobile toolchain for mobile/. Build and run both here, never on the Mac host.
# The image is linux/amd64 because Android build-tools and aapt2 ship
# x86_64 Linux binaries only. The base is the noble (24.04) tag, not dotnet:10.0
# (26.04): under Rosetta, GNU tar from 26.04 fails every extract with
# "Function not implemented".
# Bump these pins together with CI's flutter-version.
ARG FLUTTER_VERSION=3.47.6
ARG FLUTTER_SHA256=f1631b9c2c8b3529323db412b0d1beacf4a748f8783b0d7cf599a8fd5f461675
ARG ANDROID_CMDLINE_TOOLS_BUILD=17093898
ARG ANDROID_CMDLINE_TOOLS_SHA1=004febf4fc1c08a429c3a8bb9811ce5b48c69652
# What the first debug build otherwise downloads: the app compiles against
# android-36, a resolved plugin against android-35, Flutter 3.47.6 sets
# ndkVersion 28.2.13676358, and the build also installs CMake 3.22.1.
ARG ANDROID_PLATFORMS="platforms;android-36 platforms;android-35"
ARG ANDROID_BUILD_TOOLS=36.0.0
ARG ANDROID_NDK=28.2.13676358
ARG ANDROID_CMAKE=3.22.1

RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        git curl jq ca-certificates unzip xz-utils zip openjdk-17-jdk-headless \
    && apt-get clean \
    && rm -rf /var/lib/apt/lists/*

ENV FLUTTER_HOME=/opt/flutter \
    ANDROID_HOME=/opt/android-sdk \
    JAVA_HOME=/usr/lib/jvm/java-17-openjdk-amd64
ENV PATH=${FLUTTER_HOME}/bin:${ANDROID_HOME}/cmdline-tools/latest/bin:${ANDROID_HOME}/platform-tools:${PATH}

RUN curl -fsSL -o /tmp/flutter.tar.xz \
        "https://storage.googleapis.com/flutter_infra_release/releases/stable/linux/flutter_linux_${FLUTTER_VERSION}-stable.tar.xz" \
    && echo "${FLUTTER_SHA256}  /tmp/flutter.tar.xz" | sha256sum -c - \
    && tar -xJf /tmp/flutter.tar.xz -C /opt \
    && rm /tmp/flutter.tar.xz \
    && curl -fsSL -o /tmp/cmdline-tools.zip \
        "https://dl.google.com/android/repository/commandlinetools-linux-${ANDROID_CMDLINE_TOOLS_BUILD}_latest.zip" \
    && echo "${ANDROID_CMDLINE_TOOLS_SHA1}  /tmp/cmdline-tools.zip" | sha1sum -c - \
    && mkdir -p "${ANDROID_HOME}/cmdline-tools" \
    && unzip -q /tmp/cmdline-tools.zip -d /tmp/cmdline-tools \
    && mv /tmp/cmdline-tools/cmdline-tools "${ANDROID_HOME}/cmdline-tools/latest" \
    && rm -rf /tmp/cmdline-tools /tmp/cmdline-tools.zip \
    && yes | sdkmanager --licenses > /dev/null \
    && sdkmanager --install "platform-tools" ${ANDROID_PLATFORMS} "build-tools;${ANDROID_BUILD_TOOLS}" "ndk;${ANDROID_NDK}" "cmake;${ANDROID_CMAKE}" \
    && chown -R vscode:vscode "${FLUTTER_HOME}" "${ANDROID_HOME}"

# scripts/mobile-runner-check.sh parses the APK manifest and Info.plist with
# python3. A separate layer so adding it does not refetch the SDKs above.
RUN apt-get update \
    && apt-get install -y --no-install-recommends python3 \
    && apt-get clean \
    && rm -rf /var/lib/apt/lists/*

# Run as vscode, also under `docker compose run`, so files written into the
# bind-mounted repo are not owned by root.
USER vscode
# docker-compose.yml mounts named volumes on the pub cache, the Gradle caches
# and wrapper distributions, and ~/.android (the debug signing keystore).
# Creating them here as vscode makes a fresh volume inherit vscode ownership.
# Gradle's file watcher fails under amd64 emulation ("Couldn't poll for events").
RUN mkdir -p ~/.pub-cache ~/.gradle/caches ~/.gradle/wrapper ~/.android \
    && echo "org.gradle.vfs.watch=false" > ~/.gradle/gradle.properties \
    && git config --global --add safe.directory "${FLUTTER_HOME}" \
    && flutter config --no-analytics \
    && dart --disable-analytics \
    && flutter precache --android \
    && flutter --version
