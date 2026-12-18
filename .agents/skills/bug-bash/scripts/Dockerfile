ARG VALKEY_IMAGE=valkey/valkey:9.2-trixie
FROM ${VALKEY_IMAGE}

USER root

RUN apt-get update \
    && apt-get install -y --no-install-recommends build-essential ca-certificates python3 ruby ruby-dev \
    && rm -rf /var/lib/apt/lists/*

ARG GLIDE_CORE_REF=f342b57a00b5c7a52a38ab4a9b33559d9f34403b
ADD --chmod=0644 https://raw.githubusercontent.com/valkey-io/valkey-glide/${GLIDE_CORE_REF}/utils/cluster_manager.py /opt/cluster_manager.py

ENV GEM_HOME=/opt/glide-gems GEM_PATH=/opt/glide-gems HOME=/tmp PYTHONUNBUFFERED=1
COPY client.gem /tmp/client.gem
RUN gem install --no-document /tmp/client.gem \
    && ruby -rvalkey -e 'spec = Gem.loaded_specs.fetch("valkey-glide-rb"); abort "wrong gem" unless spec.version == Gem::Version.new(Valkey::VERSION) && $LOADED_FEATURES.include?("#{spec.full_gem_path}/lib/valkey.rb"); puts "Loaded #{spec.full_name} from #{spec.full_gem_path}"' \
    && rm /tmp/client.gem

COPY --chmod=0755 run-probe.sh /usr/local/bin/run-probe
USER 65532:65532
WORKDIR /tmp
ENTRYPOINT ["/usr/local/bin/run-probe"]
