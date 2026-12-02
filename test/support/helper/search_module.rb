# frozen_string_literal: true

module Helper
  module SearchModule
    include Helper::ModuleClient

    def search_module_setup(client)
      @capable = Helper::SearchCapability.probe_search_1_3_capability(client)
      @level = @capable ? Helper::SearchCapability.emulate_release_level(client) : nil
      hashtag = SecureRandom.hex(6)
      @index = "{#{hashtag}}idx"
      @prefix = "{#{hashtag}}doc:"
      flunk_unless_search_1_3_ready! if strict_search_1_3?
    end

    def search_module_teardown
      @client&.send_command(Valkey::RequestType::CUSTOM_COMMAND, ["FT.DROPINDEX", @index])
    rescue Valkey::CommandError
      nil
    ensure
      @client&.close
    end

    def strict_search_1_3?
      !ENV["REQUIRE_SEARCH_1_3"].to_s.empty?
    end

    def flunk_unless_search_1_3_ready!
      return if @capable && @level && Helper::Version.new(@level) >= Helper::Version.new("1.3.0")

      flunk "REQUIRE_SEARCH_1_3 is set but the server is not running Search 1.3 " \
            "(capable: #{@capable.inspect}, search.emulate-release: #{@level.inspect})"
    end

    def skip_unless_search_1_3!
      skip "search module is pre-1.3 (search.emulate-release unavailable); 1.3 tests skip on this build" unless @capable
    end

    def legacy_level?
      skip_unless_search_1_3!
      @level.nil? || Helper::Version.new(@level) < Helper::Version.new("1.3.0")
    end

    def poll_until_indexed(client, index, expected_count, timeout_secs: 10)
      deadline = Time.now + timeout_secs
      last_count = -1
      loop do
        info = client.ft_info(index)
        info = Valkey::Utils::Hashify.call(info) if info.is_a?(Array)
        raise "poll_until_indexed: FT.INFO reply for #{index} has no num_docs" unless info.key?("num_docs")

        last_count = info["num_docs"].to_i
        return if last_count >= expected_count
        if Time.now > deadline
          raise "poll_until_indexed: #{index} did not reach #{expected_count} docs within #{timeout_secs}s " \
                "(last seen: #{last_count})"
        end

        sleep 0.1
      end
    end

    def create_basic_index(client, index, prefix)
      client.ft_create(
        index,
        [Valkey::Search::TextField.new("title", sortable: true), Valkey::Search::NumericField.new("price")],
        on: :hash, prefixes: [prefix]
      )
    end

    def create_vector_index(client, index, prefix)
      client.ft_create(
        index,
        [
          Valkey::Search::TextField.new("title"),
          Valkey::Search::NumericField.new("price"),
          Valkey::Search::VectorField.flat("vec", dim: 4, metric: :l2)
        ],
        on: :hash, prefixes: [prefix]
      )
    end

    def create_hybrid_index(client, index, prefix)
      client.ft_create(
        index,
        [
          Valkey::Search::TextField.new("title"),
          Valkey::Search::VectorField.flat("vec", dim: 2, metric: :l2)
        ],
        on: :hash, prefixes: [prefix]
      )
      client.hset("#{prefix}text_winner", "title", "hello world", "vec", [1000.0, 1000.0].pack("f*"))
      client.hset("#{prefix}vector_winner", "title", "goodbye", "vec", [10.0, 10.0].pack("f*"))
      poll_until_indexed(client, index, 2)
    end
  end

  class SearchModuleStandaloneCase < Minitest::Test
    include SearchModule

    def setup
      @client = modules_standalone_client
      search_module_setup(@client)
    end

    def teardown
      search_module_teardown
    end
  end

  class SearchModuleClusterCase < Minitest::Test
    include SearchModule

    def setup
      if Helper::ModuleClient.cluster_addresses.empty?
        flunk "REQUIRE_SEARCH_1_3 is set but no cluster module endpoints are configured" if strict_search_1_3?
        skip "no cluster module endpoints configured"
      end
      @client = modules_cluster_client
      search_module_setup(@client)
    end

    def teardown
      search_module_teardown
    end

    def cluster_shards
      reply = @client.send_command(Valkey::RequestType::CUSTOM_COMMAND, %w[CLUSTER SHARDS])
      reply.map do |shard|
        shard_hash = Valkey::Utils::Hashify.call(shard)
        nodes = Array(shard_hash["nodes"]).map { |node| Valkey::Utils::Hashify.call(node) }
        {
          slot_ranges: shard_hash["slots"].each_slice(2).to_a,
          primary: nodes.find { |node| node["role"] == "master" },
          replicas: nodes.select { |node| node["role"] == "replica" }
        }
      end
    end

    def wait_until_cluster_online(timeout_secs: 30)
      deadline = Time.now + timeout_secs
      loop do
        health = cluster_node_health
        return if health.all?("online")
        raise "cluster nodes not online within #{timeout_secs}s: #{health.tally}" if Time.now > deadline

        sleep 0.2
      end
    end

    def cluster_node_health
      cluster_shards.map { |shard| shard[:primary] }.flat_map do |primary|
        route = Valkey::Route.by_address(primary["ip"], primary["port"].to_i)
        reply = @client.send_command(Valkey::RequestType::CUSTOM_COMMAND, %w[CLUSTER SHARDS], route: route)
        reply.flat_map { |shard| Array(Valkey::Utils::Hashify.call(shard)["nodes"]) }
             .map { |node| Valkey::Utils::Hashify.call(node)["health"] }
      end
    end

    def shard_for_key(shards, key)
      slot = @client.send_command(Valkey::RequestType::CUSTOM_COMMAND, ["CLUSTER", "KEYSLOT", key])
      shards.find { |shard| shard[:slot_ranges].any? { |lo, hi| slot.between?(lo, hi) } } ||
        raise("no shard owns slot #{slot} for #{key}")
    end
  end
end
