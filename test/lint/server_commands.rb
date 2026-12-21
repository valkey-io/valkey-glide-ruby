# frozen_string_literal: true

module Lint
  module ServerCommands
    # Valid values for the "rdb_*_bgsave_type" INFO persistence fields.
    # Since Valkey 9.2.
    BGSAVE_TYPES = %w[fork forkless none].freeze

    # One field from each default INFO section.
    INFO_FIELDS = {
      "server" => "redis_version",
      "clients" => "connected_clients",
      "memory" => "used_memory",
      "persistence" => "rdb_changes_since_last_save",
      "stats" => "total_commands_processed",
      "replication" => "role",
      "cpu" => "used_cpu_sys",
      "cluster" => "cluster_enabled"
    }.freeze

    def test_bgrewriteaof
      skip("BGREWRITEAOF command not implemented in backend yet")

      response = r.bgrewriteaof
      assert_equal "OK", response
    end

    def test_bgsave
      skip("BGREWRITEAOF command not implemented in backend yet")

      response = r.bgsave
      assert_equal "Background saving started", response
    end

    def test_dbsize_flushdb
      r.set("key_0", "value_0")
      r.flushdb
      assert_equal 0, r.dbsize

      r.set("key_1", "value_1")
      r.set("key_2", "value_2")
      assert_equal 2, r.dbsize
    end

    def test_info
      # All sections
      info = get_info
      INFO_FIELDS.each_value { |field| assert info.key?(field) }

      # Command stats
      info = get_info("commandstats")
      refute_empty info
      info.each do |command, stats|
        refute command.start_with?("cmdstat_")
        assert stats.key?("calls")
      end

      # Valkey 9.2+ only information
      return if version < "9.2"

      info = get_info("persistence")
      assert_includes BGSAVE_TYPES, info["rdb_current_bgsave_type"]
      assert_includes BGSAVE_TYPES, info["rdb_last_bgsave_type"]

      remaining = info["forkless_estimated_seconds_remaining"]
      assert_operator remaining.to_i, :>=, -1

      return unless cluster_mode?

      info = get_info("cluster_info")
      assert_operator info["cluster_io_main_thread_fallbacks"].to_i, :>=, 0
    end

    def test_time
      result = r.time

      assert_kind_of Array, result
      assert_equal 2, result.size

      # convert to Ruby Time and assert it's close to now
      now = Time.now.to_f
      valkey_time = result[0].to_i + (result[1].to_i / 1_000_000.0)

      assert_in_delta now, valkey_time, 5.0 # within 5 seconds of system time
    end

    def test_lastsave_save
      before = r.lastsave
      assert_kind_of Integer, before
      assert_operator before, :>, 0

      skip("SAVE command not implemented in backend yet")
      r.set("test:lastsave", "123")
      r.save

      after = r.lastsave
      assert_kind_of Integer, after
      assert_operator after, :>=, before
    end

    def test_slaveof
      skip("SLAVEOF not implemented in backend yet")

      # Change this to a real Valkey/Redis master IP & port if available in test env
      host = "127.0.0.1"
      port = 6379

      response = r.slaveof(host, port)
      assert_equal "OK", response
    end

    def test_slowlog_len
      skip("SLOWLOG is a per-node command and returns a multi-node response in cluster mode") if cluster_mode?

      assert_kind_of Integer, r.slowlog(:len)
    end

    def test_slowlog_get
      skip("SLOWLOG is a per-node command and returns a multi-node response in cluster mode") if cluster_mode?

      assert_kind_of Array, r.slowlog(:get)
    end

    def test_slowlog_get_with_length
      skip("SLOWLOG is a per-node command and returns a multi-node response in cluster mode") if cluster_mode?

      assert_kind_of Array, r.slowlog(:get, 2)
    end

    def test_slowlog_reset
      skip("SLOWLOG is a per-node command and returns a multi-node response in cluster mode") if cluster_mode?

      assert_equal "OK", r.slowlog(:reset)
    end

    # Both spellings must dispatch. Asserted against invariant results rather than
    # by comparing two LEN calls, whose values can legitimately differ if the
    # slowlog threshold is low enough for the first call to log itself.
    def test_slowlog_accepts_string_and_symbol_subcommands
      skip("SLOWLOG is a per-node command and returns a multi-node response in cluster mode") if cluster_mode?

      assert_equal "OK", r.slowlog(:reset)
      assert_equal "OK", r.slowlog("RESET")
      assert_kind_of Integer, r.slowlog(:len)
      assert_kind_of Integer, r.slowlog("LEN")
      assert_kind_of Array, r.slowlog(:get)
      assert_kind_of Array, r.slowlog("GET")
    end

    # Exercises the full round trip: that GET actually returns logged entries and
    # that `length` is passed through as a command argument rather than dropped.
    def test_slowlog_get_returns_entries_and_honours_length
      skip("SLOWLOG is a per-node command and returns a multi-node response in cluster mode") if cluster_mode?

      # Fall back to the server default rather than skipping the restore, so a
      # surprising CONFIG GET shape can never leave this shared server logging
      # every command for the remainder of the run.
      original = r.config_get("slowlog-log-slower-than")["slowlog-log-slower-than"] || "10000"
      mutated = true
      r.config_set("slowlog-log-slower-than", "0") # log every command
      r.slowlog(:reset)
      r.ping

      entries = r.slowlog(:get)
      refute_empty entries
      assert_kind_of Array, entries.first
      assert_equal 1, r.slowlog(:get, 1).length
    ensure
      if mutated
        r.config_set("slowlog-log-slower-than", original)
        r.slowlog(:reset)
      end
    end

    def test_slowlog_unknown_subcommand_raises_argument_error
      error = assert_raises(ArgumentError) { r.slowlog(:nope) }
      assert_match(/Unknown SLOWLOG subcommand/, error.message)
    end

    # SLOWLOG HELP has no RequestType constant, so it is rejected explicitly
    # rather than surfacing as a confusing TypeError. Use `call("SLOWLOG", "HELP")`
    # if the raw help text is needed.
    def test_slowlog_help_raises_argument_error
      assert_raises(ArgumentError) { r.slowlog(:help) }
    end

    def test_sync
      skip("SYNC command not implemented in backend yet")

      response = r.sync
      # The response can be nil or specific based on backend implementation
      assert response.nil? || response.is_a?(String), "Expected sync to return nil or a String"
    end

    def test_config_set
      response = r.config(:set, "maxmemory", "100mb")
      assert_equal "OK", response
    end

    def test_config_get
      r.config(:set, "maxmemory", "100mb")
      result = r.config(:get, "maxmemory")
      assert_kind_of Hash, result
      assert result.key?("maxmemory"), "Expected key 'maxmemory' in result"
      assert_equal "104857600", result["maxmemory"] # 100mb in bytes
    end

    def test_config_resetstat
      response = r.config(:resetstat)
      assert_equal "OK", response
    end

    def test_config_rewrite
      # CONFIG REWRITE may fail with read-only file system or succeed
      result = r.config(:rewrite)
      assert_equal "OK", result
    rescue Valkey::CommandError => error
      # Expected error when config file is read-only or other file system issues
      assert error.message.include?("Read-only") || error.message.include?("file system") ||
             error.message.include?("config"),
             "Expected config rewrite error about file system or config, got: #{error.message}"
    end

    def test_config_invalid
      assert_raises(NoMethodError) do
        r.config(:nonexistent)
      end
    end

    def test_client_id
      assert_kind_of Integer, r.client(:id)
    end

    def test_client_set_get_name
      r.client(:set_name, "test_client")
      assert_equal "test_client", r.client(:get_name)

      # Reset to default name
      r.client(:set_name, "")
      assert_nil r.client(:get_name)
    end

    def test_client_list
      response = r.client(:list)
      assert_kind_of Array, response
      assert response.all?(Hash), "Expected all clients to be represented as Hashes"
    end

    def test_client_pause_unpause
      assert_equal "OK", r.client(:pause, 100) # Pause for 100 milliseconds
      sleep(0.2)
      assert_equal "OK", r.client(:unpause)
    end

    def test_client_info
      response = r.client(:info)
      assert_kind_of String, response
      assert response.include?("id"), "Expected client info to contain 'id'"
      assert response.include?("name"), "Expected client info to contain 'name'"
    end

    def test_client_set_info
      # CLIENT SETINFO was introduced in Redis 7.2.
      # Skipped on Redis 7.0, 6.2, and earlier versions.
      omit_version("7.2")
      assert_equal "OK", r.client(:set_info, 'lib-name', 'valkey') # TODO: 'implementing lib-var'
      assert_raises(Valkey::CommandError) do
        r.client(:set_info, 'foo', '0.0.1')
      end
    end

    def test_client_kill
      # CLIENT KILL by address doesn't work reliably in cluster mode because
      # the command may be routed to a different node than where the client is connected
      skip("CLIENT KILL by address not reliable in cluster mode") if cluster_mode?

      # Create a second client connection using the proper helper
      extra_client = _new_client
      sleep(0.5) # Ensure the new client created

      addr = extra_client.client(:info)[/addr=(\S+)/, 1]
      skip("No client address found for extra client") unless addr

      # TODO: legacy `CLIENT KILL <addr>` response type is broken upstream; it
      # raises instead of returning "OK". Remove assert_raises once fixed.
      # https://github.com/valkey-io/valkey-glide-ruby/issues/256
      assert_raises(Valkey::CommandError) do
        extra_client.client(:kill, addr)
        # assert_equal "OK",  extra_client.client(:kill, addr)
      end
    end

    def test_client_kill_simple
      # CLIENT KILL by address doesn't work reliably in cluster mode because
      # the command may be routed to a different node than where the client is connected
      skip("CLIENT KILL by address not reliable in cluster mode") if cluster_mode?

      # Create a second client connection using the proper helper
      extra_client = _new_client
      sleep(0.5) # Give it a moment to register with the server

      addr = extra_client.client(:info)[/addr=(\S+)/, 1]
      skip("No client address found to kill") unless addr

      # TODO: legacy `CLIENT KILL <addr>` response type is broken upstream; it
      # raises instead of returning "OK". Restore `assert_equal "OK"` once fixed.
      # https://github.com/valkey-io/valkey-glide-ruby/issues/256
      assert_raises(Valkey::CommandError) do
        extra_client.client(:kill_simple, addr)
        # assert_equal "OK",  extra_client.client(:kill_simple, addr)
      end
    end

    def test_client_no_evict
      # CLIENT NO-EVICT was introduced in Redis 7.0.
      # Skipped on Redis 6.2 and earlier versions.
      omit_version("7.0")
      assert_equal "OK", r.client_no_evict(:on)
      assert_equal "OK", r.client_no_evict(:off)
      assert_raises(Valkey::CommandError) do
        r.client_no_evict(:xyz)
      end
    end

    def test_client_no_touch
      # CLIENT NO-TOUCH was introduced in Redis 7.2.
      # Skipped on Redis 7.0, 6.2, and earlier versions.
      omit_version("7.2")
      assert_equal "OK", r.client_no_touch(:on)
      assert_equal "OK", r.client_no_touch(:off)
      assert_raises(Valkey::CommandError) do
        r.client_no_touch(:xyz)
      end
    end

    # ACL Commands Tests

    def test_acl_whoami
      username = r.acl_whoami
      assert_kind_of String, username
      assert_equal "default", username
    end

    def test_acl_users
      users = r.acl_users
      assert_kind_of Array, users
      assert_includes users, "default"
    end

    def test_acl_list
      rules = r.acl_list
      assert_kind_of Array, rules
      assert(rules.any? { |rule| rule.start_with?("user default") })
    end

    def test_acl_cat
      categories = r.acl_cat
      assert_kind_of Array, categories
      assert_includes categories, "read"
      assert_includes categories, "write"
    end

    def test_acl_cat_with_category
      commands = r.acl_cat("read")
      assert_kind_of Array, commands
      assert_includes commands, "get"
    end

    def test_acl_genpass
      password = r.acl_genpass
      assert_kind_of String, password
      assert_equal 64, password.length # 256 bits = 64 hex chars
    end

    def test_acl_genpass_with_bits
      password = r.acl_genpass(128)
      assert_kind_of String, password
      assert_equal 32, password.length # 128 bits = 32 hex chars
    end

    def test_acl_setuser_and_getuser
      assert_equal "OK", r.acl_setuser("testuser", "on", ">testpass", "~*", "+@read")

      user_info = r.acl_getuser("testuser")
      r.acl_deluser("testuser")
      refute_nil user_info

      target_version "7.0" do
        assert_kind_of Hash, user_info
        assert_includes user_info["flags"], "on"
        assert_includes user_info["commands"], "+@read"
        assert_equal "~*", user_info["keys"]
        refute_empty user_info["passwords"]
      end
    end

    def test_acl_deluser
      r.acl_setuser("tempuser", "on")

      deleted = r.acl_deluser("tempuser")
      assert_equal 1, deleted

      deleted = r.acl_deluser("nonexistent")
      assert_equal 0, deleted
    end

    def test_acl_deluser_multiple
      r.acl_setuser("user1", "on")
      r.acl_setuser("user2", "on")

      deleted = r.acl_deluser("user1", "user2")
      assert_equal 2, deleted
    end

    def test_acl_getuser_nonexistent
      user_info = r.acl_getuser("nonexistent")
      assert_nil user_info
    end

    def test_acl_dryrun
      # ACL DRYRUN was introduced in Redis 7.0.
      # Skipped on Redis 6.2 and earlier versions.
      omit_version("7.0")
      result = r.acl_dryrun("default", "get", "key1")
      assert_equal "OK", result
    end

    def test_acl_dryrun_denied
      # ACL DRYRUN was introduced in Redis 7.0.
      # Skipped on Redis 6.2 and earlier versions.
      omit_version("7.0")
      r.acl_setuser("limiteduser", "on", ">pass", "~*", "+@read", "-set")

      result = r.acl_dryrun("limiteduser", "set", "key1", "value")
      assert_kind_of String, result
      assert result.include?("permission") || result.include?("denied") || result.include?("no permissions")

      r.acl_deluser("limiteduser")
    end

    def test_acl_log
      log = r.acl_log
      assert_kind_of Array, log
    end

    def test_acl_log_with_count
      log = r.acl_log(5)
      assert_kind_of Array, log
      assert log.length <= 5
    end

    def test_acl_log_reset
      result = r.acl_log("RESET")
      assert_equal "OK", result

      log = r.acl_log
      assert_kind_of Array, log
    end

    def test_acl_load
      skip("ACL LOAD requires aclfile configuration")

      assert_equal "OK", r.acl_load
    end

    def test_acl_save
      skip("ACL SAVE requires aclfile configuration")

      assert_equal "OK", r.acl_save
    end

    def test_acl_convenience_method_whoami
      username = r.acl(:whoami)
      assert_equal "default", username
    end

    def test_acl_convenience_method_users
      users = r.acl(:users)
      assert_kind_of Array, users
      assert_includes users, "default"
    end

    def test_acl_convenience_method_cat
      categories = r.acl(:cat)
      assert_kind_of Array, categories
      assert_includes categories, "read"
    end

    def test_acl_convenience_method_genpass
      password = r.acl(:genpass)
      assert_kind_of String, password
      assert_equal 64, password.length
    end

    def test_acl_convenience_method_setuser_deluser
      assert_equal "OK", r.acl(:setuser, "convuser", "on")
      assert_equal 1, r.acl(:deluser, "convuser")
    end

    def test_latency_doctor
      # Enable latency monitoring first
      r.config_set("latency-monitor-threshold", "100")

      # LATENCY DOCTOR returns a human-readable string (or Hash in cluster mode)
      result = r.latency_doctor
      if result.is_a?(Hash)
        # In cluster mode, returns {"host:port" => "message", ...}
        result.each_value { |value| assert_kind_of String, value }
      elsif result.is_a?(Array)
        assert result.size >= 2, "Expected array with at least 2 elements"
        assert_kind_of String, result[1], "Expected second element to be a String"
        assert !result[1].empty?, "Expected latency_doctor string to be non-empty"
      else
        assert_kind_of String, result
        assert !result.empty?, "Expected latency_doctor to return a non-empty string"
      end
    rescue Valkey::CommandError => error
      # Skip if latency monitoring is not available or not enabled
      if error.message.include?("LATENCY") || error.message.include?("unknown")
        skip("LATENCY DOCTOR not available: #{error.message}")
      end
      raise
    end

    def test_latency_graph
      # Enable latency monitoring first
      r.config_set("latency-monitor-threshold", "100")

      # LATENCY GRAPH requires an event name
      result = r.latency_graph("command")
      assert_kind_of String, result
      # Graph may be empty if no events recorded, but should still return a string
    rescue Valkey::CommandError => error
      # Skip if latency monitoring is not available, event doesn't exist, or no samples
      if error.message.include?("LATENCY") || error.message.include?("unknown") || error.message.include?("No samples")
        skip("LATENCY GRAPH not available: #{error.message}")
      end
      raise
    end

    def test_latency_histogram
      # Enable latency monitoring first
      r.config_set("latency-monitor-threshold", "100")

      r.set("latency-histogram-probe", "value")
      r.get("latency-histogram-probe")

      # LATENCY HISTOGRAM without arguments returns all histograms
      all_histograms = r.latency_histogram
      assert_kind_of Hash, all_histograms
      refute_empty all_histograms

      # LATENCY HISTOGRAM with specific commands
      result = r.latency_histogram("SET", "GET")
      assert_kind_of Hash, result

      return if cluster_mode?

      assert_includes result.keys, "set"
      assert_includes result.keys, "get"
      assert_kind_of Integer, result.dig("set", "calls")
      assert_kind_of Hash, result.dig("set", "histogram_usec")
      refute_empty result.dig("set", "histogram_usec")
    rescue Valkey::CommandError => error
      # Skip if latency monitoring is not available
      if error.message.include?("LATENCY") || error.message.include?("unknown")
        skip("LATENCY HISTOGRAM not available: #{error.message}")
      end
      raise
    end

    def test_latency_history
      # Enable latency monitoring first
      r.config_set("latency-monitor-threshold", "100")

      # LATENCY HISTORY requires an event name
      result = r.latency_history("command")
      if result.is_a?(Hash)
        # In cluster mode, returns {"host:port" => [...], ...}
        result.each_value { |value| assert_kind_of Array, value }
      elsif result.is_a?(String)
        # No samples available - this is valid
        assert !result.empty?, "Expected non-empty string response"
      else
        assert_kind_of Array, result
        entries = result.reject { |reply_entry| reply_entry.is_a?(String) && reply_entry.include?(":") }
        entries.each do |entry|
          next unless entry.is_a?(Array) && entry.size >= 2

          assert_equal 2, entry.size, "Expected each history entry to be [timestamp, latency]"
          assert_kind_of Integer, entry[0], "Expected timestamp to be an Integer"
          assert_kind_of Integer, entry[1], "Expected latency to be an Integer"
        end
      end
    rescue Valkey::CommandError => error
      # Skip if latency monitoring is not available or event doesn't exist
      if error.message.include?("LATENCY") || error.message.include?("unknown") || error.message.include?("No samples")
        skip("LATENCY HISTORY not available: #{error.message}")
      end
      raise
    end

    def test_latency_latest
      # Enable latency monitoring first
      r.config_set("latency-monitor-threshold", "100")

      # LATENCY LATEST returns latest latency events
      result = r.latency_latest
      if result.is_a?(Hash)
        # In cluster mode, returns {"host:port" => [...], ...}
        result.each_value { |value| assert_kind_of Array, value }
      elsif result.is_a?(String)
        # No samples available - this is valid
        assert !result.empty?, "Expected non-empty string response"
      else
        assert_kind_of Array, result
        entries = result.reject { |reply_entry| reply_entry.is_a?(String) && reply_entry.include?(":") }
        entries.each do |entry|
          next unless entry.is_a?(Array) && entry.size >= 4

          assert entry.size >= 4, "Expected each latest entry to have at least 4 elements"
          assert_kind_of String, entry[0], "Expected event name to be a String"
          assert_kind_of Integer, entry[1], "Expected timestamp to be an Integer"
          assert_kind_of Integer, entry[2], "Expected latest latency to be an Integer"
          assert_kind_of Integer, entry[3], "Expected max latency to be an Integer"
        end
      end
    rescue Valkey::CommandError => error
      # Skip if latency monitoring is not available
      if error.message.include?("LATENCY") || error.message.include?("unknown")
        skip("LATENCY LATEST not available: #{error.message}")
      end
      raise
    end

    def test_latency_reset
      # Enable latency monitoring first
      r.config_set("latency-monitor-threshold", "100")

      # LATENCY RESET without arguments resets all events
      result = r.latency_reset
      assert_kind_of Integer, result
      assert result >= 0, "Expected reset count to be non-negative"

      # LATENCY RESET with specific events
      result = r.latency_reset("command", "fast-command")
      assert_kind_of Integer, result
      assert result >= 0, "Expected reset count to be non-negative"
    rescue Valkey::CommandError => error
      # Skip if latency monitoring is not available
      if error.message.include?("LATENCY") || error.message.include?("unknown")
        skip("LATENCY RESET not available: #{error.message}")
      end
      raise
    end

    def test_memory_doctor
      # MEMORY DOCTOR returns a human-readable string (or Hash in cluster mode)
      result = r.memory_doctor
      if result.is_a?(Hash)
        # In cluster mode, returns {"host:port" => "message", ...}
        result.each_value do |msg|
          assert_kind_of String, msg
          assert !msg.empty?, "Expected memory_doctor message to be non-empty"
        end
      elsif result.is_a?(Array)
        messages = result.reject { |message| message.is_a?(String) && message.match?(/^\d+\.\d+\.\d+\.\d+:\d+$/) }
        assert !messages.empty?, "Expected memory_doctor to return at least one message"
        messages.each do |msg|
          assert_kind_of String, msg
          assert !msg.empty?, "Expected memory_doctor message to be non-empty"
        end
      else
        assert_kind_of String, result
        assert !result.empty?, "Expected memory_doctor to return a non-empty string"
      end
    rescue Valkey::CommandError => error
      # Skip if MEMORY command is not available
      if error.message.include?("MEMORY") || error.message.include?("unknown")
        skip("MEMORY DOCTOR not available: #{error.message}")
      end
      raise
    end

    def test_memory_malloc_stats
      # MEMORY MALLOC-STATS returns allocator statistics
      # In cluster mode, returns an Array with results from multiple nodes
      skip("MEMORY MALLOC-STATS returns multi-node response in cluster mode") if cluster_mode?

      result = r.memory_malloc_stats
      assert_kind_of String, result
      # Result may be empty or contain allocator statistics
    rescue Valkey::CommandError => error
      # Skip if MEMORY command is not available
      if error.message.include?("MEMORY") || error.message.include?("unknown")
        skip("MEMORY MALLOC-STATS not available: #{error.message}")
      end
      raise
    end

    def test_memory_purge
      # MEMORY PURGE returns "OK"
      result = r.memory_purge
      assert_equal "OK", result
    rescue Valkey::CommandError => error
      # Skip if MEMORY command is not available
      if error.message.include?("MEMORY") || error.message.include?("unknown")
        skip("MEMORY PURGE not available: #{error.message}")
      end
      raise
    end

    def test_memory_stats
      # MEMORY STATS returns a hash of memory statistics (or array in cluster mode)
      result = r.memory_stats
      if result.is_a?(Array)
        # In cluster mode, may return array with server info and hash responses
        # Find hash responses and validate them
        hashes = result.grep(Hash)
        assert !hashes.empty?, "Expected memory_stats to return at least one hash"
        hashes.each do |stats|
          # Check for any common memory stats keys (more flexible)
          has_stats = stats.key?("peak.allocated") || stats.key?("total.allocated") || stats.key?("keys.count") ||
                      stats.key?("used_memory") || stats.key?("used_memory_human") || stats.key?("used_memory_peak") ||
                      !stats.empty?
          assert has_stats, "Expected memory_stats hash to contain meaningful statistics"
        end
      else
        assert_kind_of Hash, result
        # Check for any common memory stats keys (more flexible)
        has_stats = result.key?("peak.allocated") || result.key?("total.allocated") || result.key?("keys.count") ||
                    result.key?("used_memory") || result.key?("used_memory_human") || result.key?("used_memory_peak") ||
                    !result.empty?
        assert has_stats, "Expected memory_stats to return meaningful statistics"
      end
    rescue Valkey::CommandError => error
      # Skip if MEMORY command is not available
      if error.message.include?("MEMORY") || error.message.include?("unknown")
        skip("MEMORY STATS not available: #{error.message}")
      end
      raise
    end

    def test_memory_usage
      # Create a test key
      r.set("test:memory:key", "test value")

      # MEMORY USAGE returns memory usage in bytes
      result = r.memory_usage("test:memory:key")
      assert_kind_of Integer, result
      assert result.positive?, "Expected memory usage to be positive"

      # MEMORY USAGE with samples parameter
      result = r.memory_usage("test:memory:key", samples: 10)
      assert_kind_of Integer, result
      assert result.positive?, "Expected memory usage to be positive"

      # MEMORY USAGE for non-existent key returns nil
      result = r.memory_usage("test:memory:nonexistent")
      assert_nil result

      # Clean up
      r.del("test:memory:key")
    rescue Valkey::CommandError => error
      # Skip if MEMORY command is not available
      if error.message.include?("MEMORY") || error.message.include?("unknown")
        skip("MEMORY USAGE not available: #{error.message}")
      end
      raise
    end

    def test_command
      # COMMAND returns details about all commands
      result = r.command_
      assert_kind_of Array, result
      assert !result.empty?, "Expected COMMAND to return non-empty array"
      # Each entry should be an array with command information
      result.first(5).each do |cmd_info|
        assert_kind_of Array, cmd_info
        assert cmd_info.size >= 6, "Expected command info to have at least 6 elements"
      end
    rescue Valkey::CommandError => error
      if error.message.include?("COMMAND") || error.message.include?("unknown")
        skip("COMMAND not available: #{error.message}")
      end
      raise
    end

    def test_command_count
      # COMMAND COUNT returns the total number of commands
      result = r.command_count
      assert_kind_of Integer, result
      assert result.positive?, "Expected command count to be positive"
    rescue Valkey::CommandError => error
      if error.message.include?("COMMAND") || error.message.include?("unknown")
        skip("COMMAND COUNT not available: #{error.message}")
      end
      raise
    end

    def test_command_docs
      # COMMAND DOCS without arguments returns docs for all commands
      result = r.command_docs
      assert_kind_of Hash, result
      refute_empty result, "Expected COMMAND DOCS to return a non-empty map"

      # COMMAND DOCS with specific commands is keyed by lowercase command name
      docs = r.command_docs("GET", "SET")
      assert_kind_of Hash, docs
      assert_includes docs.keys, "get"
      assert_includes docs.keys, "set"
      docs.each_value do |doc|
        assert_kind_of Hash, doc, "Expected each doc to be a Hash"
        assert doc.key?("summary") || doc.key?("since"), "Expected doc to have summary or since"
      end
    rescue Valkey::CommandError => error
      if error.message.include?("COMMAND") || error.message.include?("unknown")
        skip("COMMAND DOCS not available: #{error.message}")
      end
      raise
    end

    def test_command_get_keys
      # COMMAND GETKEYS extracts key names from a command (not positions in newer Redis versions)
      result = r.command_get_keys("GET", "mykey")
      assert_kind_of Array, result
      # Server may return key names or positions depending on version
      if result.first.is_a?(Integer)
        assert_equal [0], result, "Expected GET command to have key at position 0"
      else
        assert result.include?("mykey"), "Expected GET command to return key name 'mykey'"
      end

      # Test MSET which has multiple keys
      result = r.command_get_keys("MSET", "key1", "val1", "key2", "val2")
      assert_kind_of Array, result
      if result.first.is_a?(Integer)
        assert result.include?(0), "Expected MSET to have key at position 0"
      else
        assert result.include?("key1"), "Expected MSET to return key name 'key1'"
        assert result.include?("key2"), "Expected MSET to return key name 'key2'"
      end
    rescue Valkey::CommandError => error
      if error.message.include?("COMMAND") || error.message.include?("unknown")
        skip("COMMAND GETKEYS not available: #{error.message}")
      end
      raise
    end

    def test_command_get_keys_and_flags
      # COMMAND GETKEYSANDFLAGS extracts keys and their flags
      result = r.command_get_keys_and_flags("GET", "mykey")
      assert_kind_of Array, result
      assert !result.empty?, "Expected COMMAND GETKEYSANDFLAGS to return non-empty array"
      # Each entry should be [key_or_position, flags_array]
      # Server may return key names or positions depending on version
      result.each do |entry|
        assert_kind_of Array, entry
        assert entry.size >= 2, "Expected entry to have at least key/position and flags"
        # First element may be Integer (position) or String (key name)
        assert (entry[0].is_a?(Integer) || entry[0].is_a?(String)), "Expected first element to be Integer or String"
        assert_kind_of Array, entry[1], "Expected second element to be flags (Array)"
      end
    rescue Valkey::CommandError => error
      if error.message.include?("COMMAND") || error.message.include?("unknown")
        skip("COMMAND GETKEYSANDFLAGS not available: #{error.message}")
      end
      raise
    end

    def test_command_info
      # COMMAND INFO without arguments returns info for all commands (Redis 7.0+)
      target_version "7.0" do
        result = r.command_info
        assert_kind_of Array, result
        assert !result.empty?, "Expected COMMAND INFO to return non-empty array"
      end

      # COMMAND INFO with specific commands
      result = r.command_info("GET", "SET")
      assert_kind_of Array, result
      assert_equal 2, result.size, "Expected 2 command info entries"
      result.each do |info|
        assert_kind_of Array, info
        assert info.size >= 6, "Expected command info to have at least 6 elements"
      end
    rescue Valkey::CommandError => error
      if error.message.include?("COMMAND") || error.message.include?("unknown")
        skip("COMMAND INFO not available: #{error.message}")
      end
      raise
    end

    def test_command_list
      # COMMAND LIST without filters returns all commands
      result = r.command_list
      assert_kind_of Array, result
      assert !result.empty?, "Expected COMMAND LIST to return non-empty array"
      assert result.all?(String), "Expected all commands to be Strings"
      # Commands may be in lowercase or uppercase depending on server version
      command_names = result.map(&:upcase)
      assert command_names.include?("GET"), "Expected GET command to be in the list"
      assert command_names.include?("SET"), "Expected SET command to be in the list"

      # COMMAND LIST with ACLCAT filter
      result = r.command_list(aclcat: "read")
      assert_kind_of Array, result
      # Should return read commands
      command_names = result.map(&:upcase)
      assert command_names.include?("GET"), "Expected GET (read command) to be in filtered list"
    rescue Valkey::CommandError => error
      if error.message.include?("COMMAND") || error.message.include?("unknown")
        skip("COMMAND LIST not available: #{error.message}")
      end
      raise
    end

    def test_command_dispatcher
      # Test the dispatcher method
      count = r.command(:count)
      assert_kind_of Integer, count
      assert count.positive?

      list = r.command(:list)
      assert_kind_of Array, list
      assert !list.empty?

      info = r.command(:info, "GET")
      assert_kind_of Array, info
      assert_equal 1, info.size
    rescue Valkey::CommandError => error
      if error.message.include?("COMMAND") || error.message.include?("unknown")
        skip("COMMAND dispatcher not available: #{error.message}")
      end
      raise
    end

    def test_failover
      skip("FAILOVER command requires replication setup")

      # Basic failover
      result = r.failover
      assert_equal "OK", result
    rescue Valkey::CommandError => error
      if error.message.include?("FAILOVER") || error.message.include?("unknown") ||
         error.message.include?("replication")
        skip("FAILOVER not available or replication not configured: #{error.message}")
      end
      raise
    end

    def test_failover_with_options
      skip("FAILOVER command requires replication setup")

      # Failover with timeout
      result = r.failover(timeout: 5000)
      assert_equal "OK", result

      # Failover to specific replica
      result = r.failover(to: "127.0.0.1 6380")
      assert_equal "OK", result

      # Force failover
      result = r.failover(force: true)
      assert_equal "OK", result

      # Abort failover
      result = r.failover(abort: true)
      assert_equal "OK", result
    rescue Valkey::CommandError => error
      if error.message.include?("FAILOVER") || error.message.include?("unknown") ||
         error.message.include?("replication")
        skip("FAILOVER not available or replication not configured: #{error.message}")
      end
      raise
    end

    def test_lolwut
      # skip("LOLWUT command not implemented in backend yet")

      # LOLWUT returns ASCII art and version
      result = r.lolwut
      assert_kind_of String, result
      assert !result.empty?, "Expected LOLWUT to return non-empty string"
      # Should contain version information
      assert result.include?("Valkey") || result.include?("Redis") || result.include?("ver"),
             "Expected LOLWUT to contain version information"
    rescue Valkey::CommandError => error
      if error.message.include?("LOLWUT") || error.message.include?("unknown")
        skip("LOLWUT not available: #{error.message}")
      end
      raise
    end

    def test_lolwut_with_version
      # skip("LOLWUT command not implemented in backend yet")

      # LOLWUT with version parameter
      result = r.lolwut(5)
      assert_kind_of String, result
      assert !result.empty?, "Expected LOLWUT to return non-empty string"
    rescue Valkey::CommandError => error
      if error.message.include?("LOLWUT") || error.message.include?("unknown")
        skip("LOLWUT not available: #{error.message}")
      end
      raise
    end

    def test_psync
      # skip("PSYNC command is internal replication command")

      # PSYNC is used for partial resynchronization
      result = r.psync("?", -1)
      assert_kind_of String, result
      # Should return FULLRESYNC or CONTINUE
      assert result.include?("FULLRESYNC") || result.include?("CONTINUE"),
             "Expected PSYNC to return FULLRESYNC or CONTINUE"
    rescue Valkey::CommandError => error
      if error.message.include?("PSYNC") || error.message.include?("unknown") || error.message.include?("replication")
        skip("PSYNC not available or not in replication context: #{error.message}")
      end
      raise
    end

    def test_replconf
      # skip("REPLCONF command is internal replication command")

      # REPLCONF is used for replication configuration
      result = r.replconf("listening-port", "6380")
      assert_equal "OK", result
    rescue Valkey::CommandError => error
      if error.message.include?("REPLCONF") || error.message.include?("unknown") ||
         error.message.include?("replication")
        skip("REPLCONF not available or not in replication context: #{error.message}")
      end
      raise
    end

    def test_replicaof
      # skip("REPLICAOF command requires replication setup")

      # Make server a replica
      result = r.replicaof("127.0.0.1", 6379)
      assert_equal "OK", result

      # Promote to master
      result = r.replicaof("NO", "ONE")
      assert_equal "OK", result
    rescue Valkey::CommandError => error
      if error.message.include?("REPLICAOF") || error.message.include?("unknown") ||
         error.message.include?("replication")
        skip("REPLICAOF not available: #{error.message}")
      end
      raise
    end

    def test_restore_asking
      # skip("RESTORE-ASKING command is internal cluster command")

      # Create a test key and dump it
      r.set("test:restore:key", "test value")
      serialized = r.dump("test:restore:key")

      # RESTORE-ASKING is used in cluster mode for key migration
      result = r.restore_asking("test:restore:new", 0, serialized)
      assert_equal "OK", result

      # Verify the key was restored
      assert_equal "test value", r.get("test:restore:new")

      # Clean up
      r.del("test:restore:key", "test:restore:new")
    rescue Valkey::CommandError => error
      if error.message.include?("RESTORE") || error.message.include?("unknown") || error.message.include?("cluster")
        skip("RESTORE-ASKING not available or not in cluster mode: #{error.message}")
      end
      raise
    end

    def test_restore_asking_with_options
      # skip("RESTORE-ASKING command is internal cluster command")

      # Create a test key and dump it
      r.set("test:restore:key", "test value")
      serialized = r.dump("test:restore:key")

      # RESTORE-ASKING with replace option
      r.set("test:restore:existing", "old value")
      result = r.restore_asking("test:restore:existing", 0, serialized, replace: true)
      assert_equal "OK", result
      assert_equal "test value", r.get("test:restore:existing")

      # RESTORE-ASKING with TTL
      result = r.restore_asking("test:restore:ttl", 1000, serialized)
      assert_equal "OK", result
      ttl = r.pttl("test:restore:ttl")
      assert ttl.positive?, "Expected key to have TTL"
      assert ttl <= 1000, "Expected TTL to be <= 1000ms"

      # Clean up
      r.del("test:restore:key", "test:restore:existing", "test:restore:ttl")
    rescue Valkey::CommandError => error
      if error.message.include?("RESTORE") || error.message.include?("unknown") || error.message.include?("cluster")
        skip("RESTORE-ASKING not available or not in cluster mode: #{error.message}")
      end
      raise
    end

    def test_role
      # ROLE returns role information
      result = r.role
      assert_kind_of Array, result
      assert !result.empty?, "Expected ROLE to return non-empty array"

      # First element should be role: "master", "slave", or "sentinel"
      role = result[0]
      assert_kind_of String, role
      assert %w[master slave sentinel].include?(role),
             "Expected role to be 'master', 'slave', or 'sentinel', got: #{role}"

      if role == "master"
        # Master: ["master", replication_offset, [replica_info, ...]]
        assert result.size >= 2, "Expected master role to have at least 2 elements"
        assert_kind_of Integer, result[1], "Expected replication offset to be Integer"
        assert_kind_of Array, result[2], "Expected replicas list to be Array"
      elsif role == "slave"
        # Slave: ["slave", master_host, master_port, state, offset]
        assert result.size >= 5, "Expected slave role to have at least 5 elements"
        assert_kind_of String, result[1], "Expected master host to be String"
        assert_kind_of Integer, result[2], "Expected master port to be Integer"
        assert_kind_of String, result[3], "Expected replication state to be String"
        assert_kind_of Integer, result[4], "Expected replication offset to be Integer"
      end
    rescue Valkey::CommandError => error
      if error.message.include?("ROLE") || error.message.include?("unknown")
        skip("ROLE not available: #{error.message}")
      end
      raise
    end

    def test_swapdb
      # skip("SWAPDB command not implemented in backend yet")

      # Set a key in database 0
      r.select(0)
      r.set("test:swapdb:key", "db0_value")

      # Set a different key in database 1
      r.select(1)
      r.set("test:swapdb:key", "db1_value")

      # Swap databases 0 and 1
      r.select(0)
      result = r.swapdb(0, 1)
      assert_equal "OK", result

      # Verify the swap
      assert_equal "db1_value", r.get("test:swapdb:key")

      r.select(1)
      assert_equal "db0_value", r.get("test:swapdb:key")

      # Clean up
      r.select(0)
      r.del("test:swapdb:key")
      r.select(1)
      r.del("test:swapdb:key")
      r.select(0)
    rescue Valkey::CommandError => error
      if error.message.include?("SWAPDB") || error.message.include?("unknown") || error.message.include?("cluster")
        skip("SWAPDB not available or not supported in cluster mode: #{error.message}")
      end
      raise
    end

    private

    # Returns the INFO command response for the given section,
    # or for the default sections if not specified.
    # In cluster mode, returns only the first node's reply.
    def get_info(section = nil)
      result = r.info(section)
      assert_kind_of Hash, result
      cluster_mode? ? result.values.first : result
    end
  end
end
