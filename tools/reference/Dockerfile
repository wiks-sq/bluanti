# The real Luanti 5.18.1: server, client, unit tests and benchmarks. Development only.
FROM debian:trixie
RUN apt-get update && apt-get install -y --no-install-recommends \
    ca-certificates git g++ cmake ninja-build pkg-config gdb python3 \
    libsdl2-dev libgl1-mesa-dev libgles-dev libpng-dev libjpeg-dev libfreetype-dev \
    libopenal-dev libvorbis-dev libogg-dev libsqlite3-dev libluajit-5.1-dev \
    libcurl4-openssl-dev libzstd-dev zlib1g-dev libgmp-dev libjsoncpp-dev libncurses-dev libzip-dev \
    xvfb xdotool imagemagick mesa-utils libgl1-mesa-dri sqlite3 zstd \
 && rm -rf /var/lib/apt/lists/*
COPY . /luanti
WORKDIR /luanti
RUN cmake -B build -GNinja -DCMAKE_BUILD_TYPE=Release -DRUN_IN_PLACE=TRUE \
      -DBUILD_SERVER=TRUE -DBUILD_CLIENT=TRUE -DBUILD_UNITTESTS=TRUE -DBUILD_BENCHMARKS=TRUE \
      -DENABLE_GETTEXT=FALSE -DENABLE_POSTGRESQL=FALSE -DENABLE_LEVELDB=FALSE -DENABLE_REDIS=FALSE \
 && cmake --build build -j12
