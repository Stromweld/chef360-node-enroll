# Dokken platform image with Chef Infra Client 19 (chef-ice) baked in.
# Build with test/dokken/build-images.sh (downloads the license-gated package; no secrets stored here).
ARG BASE=dokken/ubuntu-24.04
FROM ${BASE}
ARG PKG=chef-ice.deb
COPY ${PKG} /tmp/${PKG}
RUN case "${PKG}" in \
      *.deb) dpkg -i /tmp/${PKG} ;; \
      *.rpm) rpm -Uvh /tmp/${PKG} ;; \
    esac && rm -f /tmp/${PKG} && chef-client --version && hab --version
