FROM rust:slim-trixie@sha256:bdf548b9314415469f081d13981d641e7720fb716ca288af2006993cdf8fd819
RUN apt update &&  DEBIAN_FRONTEND=noninteractive apt install -y wget pkg-config libasound2-dev libssl-dev
# Update the sha256 together with the version.
RUN wget https://github.com/badaix/snapcast/releases/download/v0.34.0/snapserver_0.34.0-1_amd64_trixie.deb \
 && echo "c20ade4373f486b77ec20026c88f08b35a820ab9a6548120a7886bdaa09476fb  snapserver_0.34.0-1_amd64_trixie.deb" | sha256sum -c - \
 && apt install -y ./snapserver_0.34.0-1_amd64_trixie.deb
RUN wget https://github.com/librespot-org/librespot/archive/refs/tags/v0.8.0.tar.gz \
 && echo "0e4922997e1c67d27b3f50dcc388ecb8a3c08eba23b764879071f6e9e8c07ec7  v0.8.0.tar.gz" | sha256sum -c - \
 && tar -xf v0.8.0.tar.gz
RUN cd librespot-0.8.0 && cargo build --release --locked
RUN mv librespot-0.8.0/target/release/librespot /bin/
RUN mkdir -p /root/.config/snapserver && echo '{"ConfigVersion": 2,"Groups": []}' > /root/.config/snapserver/server.json
ENTRYPOINT ["/usr/bin/snapserver"]
