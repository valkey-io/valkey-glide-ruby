# frozen_string_literal: true

module Helper
  # Verifies once, before the module tests, that every server runs Search 1.3.
  module SearchCapability
    REQUIRED_VERSION = "1.3.0"
    CONNECT_TIMEOUT_SECS = 5.0

    # MODULE LIST reports versions packed as major << 16 | minor << 8 | patch.
    def self.decode_module_version(packed)
      "#{packed >> 16}.#{(packed >> 8) & 0xff}.#{packed & 0xff}"
    end

    def self.search_module_version(module_list)
      search = module_list.find { |entry| entry["name"] == "search" }
      search && decode_module_version(search["ver"])
    end

    def self.unmet_requirements(module_list, config_reply)
      found = {
        "search module version" => search_module_version(module_list),
        "search.emulate-release" => config_reply["search.emulate-release"]
      }
      found.reject { |_name, value| value && Version.new(value) >= Version.new(REQUIRED_VERSION) }
    end

    def self.node_failures(label, module_list, config_reply)
      unmet_requirements(module_list, config_reply).map do |name, found|
        "#{label}: #{name} must be >= #{REQUIRED_VERSION}, found #{found.inspect}"
      end
    end

    def self.standalone_failures
      address = ModuleClient.standalone_address
      client = Valkey.new(host: address[:host], port: address[:port], timeout: CONNECT_TIMEOUT_SECS)
      module_list = client.send_command(Valkey::RequestType::CUSTOM_COMMAND, %w[MODULE LIST])
      config_reply = client.send_command(Valkey::RequestType::CONFIG_GET, ["search.emulate-release"])
      node_failures("#{address[:host]}:#{address[:port]}", module_list, config_reply)
    ensure
      client&.close
    end

    def self.cluster_failures
      client = Valkey.new(cluster_mode: true, nodes: ModuleClient.cluster_addresses, timeout: CONNECT_TIMEOUT_SECS)
      module_lists = client.send_command(Valkey::RequestType::CUSTOM_COMMAND, %w[MODULE LIST],
                                         route: Valkey::Route.all_primaries)
      config_replies = client.send_command(Valkey::RequestType::CONFIG_GET, ["search.emulate-release"],
                                           route: Valkey::Route.all_primaries)
      module_lists.flat_map { |node, module_list| node_failures(node, module_list, config_replies.fetch(node)) }
    ensure
      client&.close
    end

    def self.failures
      standalone_failures + cluster_failures
    end

    def self.verify!
      unmet = failures
      return puts("Search #{REQUIRED_VERSION} preflight passed") if unmet.empty?

      abort "Module tests require Search #{REQUIRED_VERSION} with search.emulate-release >= " \
            "#{REQUIRED_VERSION}; start servers with utils/run-modules-ci-locally.sh\n#{unmet.join("\n")}"
    end
  end
end
