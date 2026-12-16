# Runner image: the openshell CLI plus the pi demo scripts, so the demos can run inside the cluster.
FROM registry.access.redhat.com/ubi9/ubi-minimal

ARG OPENSHELL_VERSION=0.1.12
ARG OPENSHELL_REPO=ai-openshell/openshell

RUN microdnf install -y tar gzip openssh-clients && microdnf clean all

# Static (musl) CLI build, verified against the release's published checksums.
RUN set -eux; \
    asset=openshell-x86_64-unknown-linux-musl.tar.gz; \
    base=https://github.com/${OPENSHELL_REPO}/releases/download/v${OPENSHELL_VERSION}; \
    cd /tmp; \
    curl -fsSL -o "$asset" "$base/$asset"; \
    curl -fsSL -o sums "$base/openshell-checksums-sha256.txt"; \
    grep " $asset\$" sums | sha256sum -c -; \
    tar -xzf "$asset" -C /usr/local/bin openshell; \
    rm -f "$asset" sums; \
    openshell --version

COPY run.sh provider-setup.sh start-sandbox.sh allow-model.sh policy.yaml test-policy.sh test-agent.sh pi-run.sh provider-maas.yaml /opt/pi/
RUN chmod 755 /opt/pi/*.sh

ENV HOME=/tmp/home
USER 1001
ENTRYPOINT ["/opt/pi/run.sh"]
