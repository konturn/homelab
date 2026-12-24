FROM python:3.15.3-slim@sha256:614f36057c9e5cc2d5e0f537d9e6986170e27bc010d05aefe969ab3e11da9f5f

RUN pip install --no-cache-dir websockify==0.13.0

RUN apt-get update && apt-get install -y --no-install-recommends wget ca-certificates && rm -rf /var/lib/apt/lists/*

# Update the sha256 together with the version.
RUN mkdir -p /opt/novnc && \
    wget -qO /tmp/novnc.tar.gz https://github.com/novnc/noVNC/archive/refs/tags/v1.5.0.tar.gz && \
    echo "6a73e41f98388a5348b7902f54b02d177cb73b7e5eb0a7a0dcf688cc2c79b42a  /tmp/novnc.tar.gz" | sha256sum -c - && \
    tar xzf /tmp/novnc.tar.gz --strip-components=1 -C /opt/novnc && \
    rm /tmp/novnc.tar.gz

EXPOSE 6080

ENV VNCSERVER=localhost
ENV VNCPORT=5900

# websockify listens on 6080 and only reads /opt/novnc, so it needs no root.
USER 65534:65534

CMD websockify --web=/opt/novnc 6080 ${VNCSERVER}:${VNCPORT}
