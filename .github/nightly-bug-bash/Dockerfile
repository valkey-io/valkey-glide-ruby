FROM ubuntu:24.04

RUN apt-get update \
    && apt-get install -y --no-install-recommends build-essential ca-certificates python3 ruby ruby-dev \
    && rm -rf /var/lib/apt/lists/*

ENV GEM_HOME=/opt/glide-gems GEM_PATH=/opt/glide-gems HOME=/tmp PYTHONUNBUFFERED=1
COPY nightly.gem /tmp/nightly.gem
RUN gem install --no-document /tmp/nightly.gem \
    && ruby -rvalkey -e 'spec = Gem.loaded_specs.fetch("valkey-glide-rb"); abort "wrong gem" unless spec.version == Gem::Version.new(Valkey::VERSION) && $LOADED_FEATURES.include?("#{spec.full_gem_path}/lib/valkey.rb"); puts "Loaded #{spec.full_name} from #{spec.full_gem_path}"' \
    && rm /tmp/nightly.gem

COPY --chmod=0755 valkey-server valkey-cli /usr/local/bin/
COPY cluster_manager.py /opt/cluster_manager.py
COPY --chmod=0755 run-probe.sh /usr/local/bin/run-probe
USER 65532:65532
WORKDIR /tmp
ENTRYPOINT ["/usr/local/bin/run-probe"]
