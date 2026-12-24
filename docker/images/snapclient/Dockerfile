FROM rust:slim-trixie@sha256:bdf548b9314415469f081d13981d641e7720fb716ca288af2006993cdf8fd819
RUN apt update &&  DEBIAN_FRONTEND=noninteractive apt install -y wget pkg-config libasound2-dev
# Update the sha256 together with the version.
RUN wget https://github.com/badaix/snapcast/releases/download/v0.34.0/snapclient_0.34.0-1_amd64_trixie.deb \
 && echo "3992289ab90484494db0032d0e85b49ad59c37f86b5e5af8a6a86307c399812b  snapclient_0.34.0-1_amd64_trixie.deb" | sha256sum -c - \
 && apt install -y ./snapclient_0.34.0-1_amd64_trixie.deb
ENTRYPOINT ["/usr/bin/snapclient"]
