# frozen_string_literal: true

class Valkey
  module Commands
    # this module contains commands related to server management.
    #
    # @see https://valkey.io/commands/#server
    module ServerCommands
      # Asynchronously rewrite the append-only file.
      #
      # @param [Valkey::Route, nil] route - cluster routing. On cluster the default is all primaries,
      #   so the reply is a per-node Hash even with no route. A single-node route returns a String.
      #
      # @return [String, Hash{String => String}]
      def bgrewriteaof(route: nil)
        send_command(RequestType::BG_REWRITE_AOF, [], route: route)
      end

      # Asynchronously save the dataset to disk.
      #
      # @param [Valkey::Route, nil] route - cluster routing. On cluster the default is all primaries,
      #   so the reply is a per-node Hash even with no route. A single-node route returns a String.
      #
      # @return [String, Hash{String => String}]
      def bgsave(route: nil)
        send_command(RequestType::BG_SAVE, [], route: route)
      end

      # Get or set server configuration parameters.
      #
      # @param [Symbol] action - e.g. `:get`, `:set`, `:resetstat`
      #
      # @return [String, Hash] string reply, or hash when retrieving more than one
      #   property with `CONFIG GET`
      def config(action, *args)
        send("config_#{action.to_s.downcase}", *args)
      end

      # Get server configuration parameters.
      #
      # Sends the CONFIG GET command with the given arguments.
      #
      # @example Get all configuration parameters
      #   config_get('*')
      # @example Get a specific parameter
      #   config_get('maxmemory')
      #
      # @param [Array<String>] args - Configuration parameters to get
      # @param [Valkey::Route, nil] route - cluster routing. Default is a single random node.
      #   A multi-node route returns a `Hash` of `"host:port" => { parameter => value }`.
      #
      # @return [Hash] a flat `{ parameter => value }` Hash, or a per-node Hash under a
      #   multi-node route.
      def config_get(*args, route: nil)
        send_command(RequestType::CONFIG_GET, args, route: route) do |reply|
          if reply.is_a?(Array)
            Hash[*reply]
          else
            reply
          end
        end
      end

      # Set server configuration parameters.
      #
      # Sends the CONFIG SET command with the given key-value pairs.
      #
      # @example Set maxmemory to 100mb
      #   config_set('maxmemory', '100mb')
      #
      # @param [Array<String>] args - Key-value pairs to set configuration
      # @param [Valkey::Route, nil] route - cluster routing.
      #
      # @return [String] Returns "OK" if successful
      def config_set(*args, route: nil)
        send_command(RequestType::CONFIG_SET, args, route: route)
      end

      # Reset the server's statistics.
      #
      # Sends the CONFIG RESETSTAT command.
      #
      # @example
      #   config_resetstat
      #
      # @param [Valkey::Route, nil] route - cluster routing.
      #
      # @return [String] Returns "OK" if successful
      def config_resetstat(route: nil)
        send_command(RequestType::CONFIG_RESET_STAT, [], route: route)
      end

      # Rewrite the server configuration file.
      #
      # Sends the CONFIG REWRITE command.
      #
      # @example
      #   config_rewrite
      #
      # @param [Valkey::Route, nil] route - cluster routing.
      #
      # @return [String] Returns "OK" if successful
      def config_rewrite(route: nil)
        send_command(RequestType::CONFIG_REWRITE, [], route: route)
      end

      # Return the number of keys in the selected database.
      #
      # @param [Valkey::Route, nil] route - cluster routing. Multi-node routes return the
      #   aggregated sum across nodes, not a per-node Hash.
      #
      # @return [Integer]
      def dbsize(route: nil)
        send_command(RequestType::DB_SIZE, [], route: route)
      end

      # Remove all keys from all databases.
      #
      # @param [Hash] options - #   - `:async => Boolean`: async flush (default: false)
      # @param [Valkey::Route, nil] route - cluster routing.
      #
      # @return [String] `OK`
      def flushall(options = nil, route: nil)
        if options && options[:async]
          send_command(RequestType::FLUSH_ALL, ["async"], route: route)
        else
          send_command(RequestType::FLUSH_ALL, [], route: route)
        end
      end

      # Remove all keys from the current database.
      #
      # @param [Hash] options - #   - `:async => Boolean`: async flush (default: false)
      # @param [Valkey::Route, nil] route - cluster routing.
      #
      # @return [String] `OK`
      def flushdb(options = nil, route: nil)
        if options && options[:async]
          send_command(RequestType::FLUSH_DB, ["async"], route: route)
        else
          send_command(RequestType::FLUSH_DB, [], route: route)
        end
      end

      # Get information and statistics about the server.
      #
      # @param [String, Symbol, nil] cmd - section name (e.g. "commandstats")
      # @param [Valkey::Route, nil] route - cluster routing. On cluster the default is all primaries,
      #   so the reply is a per-node Hash even with no route. Standalone (or a single-node route)
      #   returns a flat Hash.
      #
      # @return [Hash] a flat `{ field => value }` Hash, or a per-node
      #   `{ "host:port" => { field => value } }` Hash under a multi-node route.
      def info(cmd = nil, route: nil)
        send_command(RequestType::INFO, [cmd].compact, route: route) do |reply|
          if reply.is_a?(Hash)
            reply.transform_values { |node_reply| parse_info_reply(node_reply, cmd) }
          elsif reply.is_a?(String)
            parse_info_reply(reply, cmd)
          else
            reply
          end
        end
      end

      private

      def parse_info_reply(reply, cmd)
        reply = Utils::HashifyInfo.call(reply)

        if cmd && cmd.to_s == "commandstats"
          reply = reply.to_h do |command_key, statistics|
            statistics = statistics.split(",").map { |statistic| statistic.split("=") }
            [command_key[/^cmdstat_(.*)$/, 1], statistics.to_h]
          end
        end

        reply
      end

      public

      # Get the UNIX time stamp of the last successful save to disk.
      #
      # @param [Valkey::Route, nil] route - cluster routing. Default is a single random node.
      #   A multi-node route returns a `Hash` of `"host:port" => Integer`.
      #
      # @return [Integer, Hash{String => Integer}]
      def lastsave(route: nil)
        send_command(RequestType::LAST_SAVE, [], route: route)
      end

      # Synchronously save the dataset to disk.
      #
      # @param [Valkey::Route, nil] route - cluster routing.
      #
      # @return [String]
      def save(route: nil)
        send_command(RequestType::SAVE, [], route: route)
      end

      # Make the server a slave of another instance, or promote it as master.
      #
      # @param [String] host - the master host
      # @param [Integer, String] port - the master port
      #
      # @return [String] `"OK"`
      def slaveof(host, port)
        send_command(RequestType::SLAVE_OF, [host, port])
      end

      # Interact with the slowlog (get, len, reset)
      #
      # @example Get the number of entries in the slowlog
      #   valkey.slowlog(:len) # => 0
      # @example Get the most recent entries
      #   valkey.slowlog(:get, 2)
      #
      # @param [String, Symbol] subcommand - one of `get`, `len`, `reset`
      # @param [Integer] length - maximum number of entries to return (`get` only)
      #
      # @return [Array<Array>, Integer, String] depends on subcommand
      #
      # @raise [ArgumentError] if the subcommand is not one of `get`, `len`, `reset`
      #
      # @see https://valkey.io/commands/slowlog/
      def slowlog(subcommand, length = nil)
        case subcommand.to_s.downcase
        when "get"
          args = []
          args << Integer(length) if length
          send_command(RequestType::SLOWLOG_GET, args)
        when "len"
          send_command(RequestType::SLOWLOG_LEN)
        when "reset"
          send_command(RequestType::SLOWLOG_RESET)
        else
          raise ArgumentError, "Unknown SLOWLOG subcommand: #{subcommand}"
        end
      end

      # Internal command used for replication.
      def sync
        send_command(RequestType::SYNC)
      end

      # Return the server time.
      #
      # @example
      #   r.time # => ["1333093196", "606806"]
      #
      # @param [Valkey::Route, nil] route - cluster routing. Default is a single random node.
      #   A multi-node route returns a `Hash` of `"host:port" => [seconds, microseconds]`.
      #
      # @return [Array<String>, Hash{String => Array<String>}] a two-element array of
      #   seconds since UNIX epoch and microseconds in the current second (both as
      #   strings), or a per-node Hash under a multi-node route. Call `.map(&:to_i)` on
      #   the array elements for arithmetic.
      def time(route: nil)
        send_command(RequestType::TIME, [], route: route)
      end

      # ACL Commands - Access Control List management

      # List the ACL categories or the commands inside a category.
      #
      # @example List all categories
      #   valkey.acl_cat
      #     # => ["keyspace", "read", "write", ...]
      # @example List commands in a category
      #   valkey.acl_cat("dangerous")
      #     # => ["flushdb", "flushall", ...]
      #
      # @param [String] category - optional category name to list commands
      #
      # @return [Array<String>] array of categories or commands
      #
      # @see https://valkey.io/commands/acl-cat/
      def acl_cat(category = nil)
        args = category ? [category] : []
        send_command(RequestType::ACL_CAT, args)
      end

      # Remove the specified ACL users.
      #
      # @example Delete a user
      #   valkey.acl_deluser("alice")
      #     # => 1
      # @example Delete multiple users
      #   valkey.acl_deluser("alice", "bob")
      #     # => 2
      #
      # @param [Array<String>] usernames - one or more usernames to delete
      #
      # @return [Integer] number of users deleted
      #
      # @see https://valkey.io/commands/acl-deluser/
      def acl_deluser(*usernames)
        send_command(RequestType::ACL_DEL_USER, usernames)
      end

      # Simulate the execution of a command by a user without actually running it.
      #
      # @example Test if user can run a command
      #   valkey.acl_dryrun("alice", "get", "key1")
      #     # => "OK"
      # @example Test a command that would be denied
      #   valkey.acl_dryrun("alice", "set", "key1", "value")
      #     # => "This user has no permissions to run the 'set' command"
      #
      # @param [String] username - the username to test
      # @param [String] command - the command to test
      # @param [Array<String>] args - command arguments
      #
      # @return [String] "OK" if allowed, or error message if denied
      #
      # @see https://valkey.io/commands/acl-dryrun/
      def acl_dryrun(username, command, *args)
        command_args = [username, command] + args
        send_command(RequestType::ACL_DRY_RUN, command_args)
      end

      # Generate a random password.
      #
      # @example Generate a password with default length
      #   valkey.acl_genpass
      #     # => "dd721260bfe1b3d9601e7fbab36de6d04e2e67b0ef1c53de59d45950db0dd3cc"
      # @example Generate a password with specific bit length
      #   valkey.acl_genpass(32)
      #     # => "355ef3dd"
      #
      # @param [Integer] bits - optional number of bits (default: 256)
      #
      # @return [String] the generated password
      #
      # @see https://valkey.io/commands/acl-genpass/
      def acl_genpass(bits = nil)
        args = bits ? [bits] : []
        send_command(RequestType::ACL_GEN_PASS, args)
      end

      # Get the rules for a specific ACL user.
      #
      # @example Get user rules
      #   valkey.acl_getuser("alice")
      #     # => {"flags" => ["on", "allkeys"], "passwords" => [...], ...}
      #
      # @param [String] username - the username to query
      #
      # @return [Hash, Array, nil] user properties (a flat name/value Array on a RESP2 connection),
      #   or nil if the user doesn't exist
      #
      # @see https://valkey.io/commands/acl-getuser/
      def acl_getuser(username)
        send_command(RequestType::ACL_GET_USER, [username])
      end

      # List the current ACL rules in ACL config file format.
      #
      # @example List all ACL rules
      #   valkey.acl_list
      #     # => ["user default on nopass ~* &* +@all", "user alice on ..."]
      #
      # @return [Array<String>] array of ACL rules
      #
      # @see https://valkey.io/commands/acl-list/
      def acl_list
        send_command(RequestType::ACL_LIST)
      end

      # Reload the ACL rules from the configured ACL file.
      #
      # @example Reload ACL from file
      #   valkey.acl_load
      #     # => "OK"
      #
      # @return [String] "OK"
      #
      # @see https://valkey.io/commands/acl-load/
      def acl_load
        send_command(RequestType::ACL_LOAD)
      end

      # List latest ACL security events.
      #
      # @example Get recent ACL log entries
      #   valkey.acl_log
      #     # => [{"count" => 1, "reason" => "auth", ...}, ...]
      # @example Get specific number of log entries
      #   valkey.acl_log(10)
      #     # => [...]
      # @example Reset the ACL log
      #   valkey.acl_log("RESET")
      #     # => "OK"
      #
      # @param [Integer, String] count_or_reset - number of entries or "RESET" to clear the log
      #
      # @return [Array<Hash>, String] array of log entries, or "OK" if reset
      #
      # @see https://valkey.io/commands/acl-log/
      def acl_log(count_or_reset = nil)
        args = count_or_reset ? [count_or_reset] : []
        send_command(RequestType::ACL_LOG, args)
      end

      # Save the current ACL rules to the configured ACL file.
      #
      # @example Save ACL to file
      #   valkey.acl_save
      #     # => "OK"
      #
      # @return [String] "OK"
      #
      # @see https://valkey.io/commands/acl-save/
      def acl_save
        send_command(RequestType::ACL_SAVE)
      end

      # Modify or create ACL rules for a user.
      #
      # @example Create a user with password
      #   valkey.acl_setuser("alice", "on", ">password", "~*", "+@all")
      #     # => "OK"
      # @example Create a read-only user
      #   valkey.acl_setuser("bob", "on", ">pass123", "~*", "+@read")
      #     # => "OK"
      # @example Disable a user
      #   valkey.acl_setuser("alice", "off")
      #     # => "OK"
      #
      # @param [String] username - the username to modify or create
      # @param [Array<String>] rules - ACL rules to apply
      #
      # @return [String] "OK"
      #
      # @see https://valkey.io/commands/acl-setuser/
      def acl_setuser(username, *rules)
        command_args = [username] + rules
        send_command(RequestType::ACL_SET_USER, command_args)
      end

      # List all configured ACL users.
      #
      # @example List all users
      #   valkey.acl_users
      #     # => ["default", "alice", "bob"]
      #
      # @return [Array<String>] array of usernames
      #
      # @see https://valkey.io/commands/acl-users/
      def acl_users
        send_command(RequestType::ACL_USERS)
      end

      # Return the username of the current connection.
      #
      # @example Get current username
      #   valkey.acl_whoami
      #     # => "default"
      #
      # @return [String] the current username
      #
      # @see https://valkey.io/commands/acl-whoami/
      def acl_whoami
        send_command(RequestType::ACL_WHOAMI)
      end

      # Control ACL configuration (convenience method).
      #
      # @example List all categories
      #   valkey.acl(:cat)
      #     # => ["keyspace", "read", ...]
      # @example Delete a user
      #   valkey.acl(:deluser, "alice")
      #     # => 1
      # @example Test command execution
      #   valkey.acl(:dryrun, "alice", "get", "key1")
      #     # => "OK"
      # @example Generate a password
      #   valkey.acl(:genpass)
      #     # => "dd721260..."
      # @example Get user info
      #   valkey.acl(:getuser, "alice")
      #     # => [...]
      # @example List all ACL rules
      #   valkey.acl(:list)
      #     # => ["user default on ...", ...]
      # @example Reload ACL from file
      #   valkey.acl(:load)
      #     # => "OK"
      # @example Get ACL log
      #   valkey.acl(:log)
      #     # => [...]
      # @example Save ACL to file
      #   valkey.acl(:save)
      #     # => "OK"
      # @example Set user rules
      #   valkey.acl(:setuser, "alice", "on", ">password")
      #     # => "OK"
      # @example List all users
      #   valkey.acl(:users)
      #     # => ["default", "alice"]
      # @example Get current username
      #   valkey.acl(:whoami)
      #     # => "default"
      #
      # @param [String, Symbol] subcommand - the subcommand
      #   (cat, deluser, dryrun, genpass, getuser, list, load, log, save, setuser, users, whoami)
      # @param [Array] args - arguments for the subcommand
      #
      # @return [Object] depends on subcommand
      def acl(subcommand, *args)
        subcommand = subcommand.to_s.downcase
        send("acl_#{subcommand}", *args)
      end

      # Perform a manual failover of a master to one of its replicas.
      #
      # @example Perform a failover
      #   valkey.failover
      #     # => "OK"
      # @example Failover to a specific replica
      #   valkey.failover(to: "127.0.0.1 6380")
      #     # => "OK"
      # @example Force failover
      #   valkey.failover(force: true)
      #     # => "OK"
      # @example Abort failover
      #   valkey.failover(abort: true)
      #     # => "OK"
      # @example Failover with timeout
      #   valkey.failover(timeout: 5000)
      #     # => "OK"
      #
      # @param [String, nil] to - host and port of the replica to promote
      # @param [Boolean] force - force failover even if the master is reachable
      # @param [Boolean] abort - abort an ongoing failover
      # @param [Integer, nil] timeout - timeout in milliseconds
      #
      # @return [String] "OK"
      #
      # @see https://valkey.io/commands/failover/
      def failover(to: nil, force: false, abort: false, timeout: nil)
        args = []
        if abort
          # ABORT is mutually exclusive: cancels an ongoing failover and
          # ignores any other arguments (matches the core GLIDE clients).
          args << "ABORT"
        else
          if to
            host, port = to.split
            args << "TO" << host << port
            # FORCE is only valid in combination with TO.
            args << "FORCE" if force
          end
          args << "TIMEOUT" << timeout.to_s if timeout
        end
        send_command(RequestType::FAIL_OVER, args)
      end

      # Display some computer art and the Valkey version.
      #
      # @example
      #   valkey.lolwut
      #     # => "Valkey ver. 7.0.0\n..."
      # @example With version
      #   valkey.lolwut(5)
      #     # => "Valkey ver. 7.0.0\n..."
      #
      # @param [Integer, nil] version - optional version number for different art
      # @param [Valkey::Route, nil] route - cluster routing. Default is a single random node.
      #   A multi-node route returns a `Hash` of `"host:port" => String`.
      #
      # @return [String, Hash{String => String}] ASCII art and version information
      #
      # @see https://valkey.io/commands/lolwut/
      def lolwut(version = nil, route: nil)
        args = version ? ["VERSION", version.to_s] : []
        send_command(RequestType::LOLWUT, args, route: route)
      end

      # Internal command used for replication (partial resynchronization).
      #
      # @example
      #   valkey.psync("?", -1)
      #     # => "+FULLRESYNC ..."
      #
      # @param [String] replication_id - the replication ID
      # @param [Integer] offset - the replication offset
      #
      # @return [String] replication stream data
      #
      # @see https://valkey.io/commands/psync/
      def psync(replication_id, offset)
        send_command(RequestType::PSYNC, [replication_id, offset.to_s])
      end

      # Internal command used for replication configuration.
      #
      # @example Set listening port
      #   valkey.replconf("listening-port", "6380")
      #     # => "OK"
      # @example Send ACK
      #   valkey.replconf("ACK", "1000")
      #     # => "OK"
      #
      # @param [Array<String>] args - configuration arguments
      #
      # @return [String, Array] depends on the configuration command
      #
      # @see https://valkey.io/commands/replconf/
      def replconf(*args)
        send_command(RequestType::REPL_CONF, args)
      end

      # Make the server a replica of another instance, or promote it as master.
      #
      # @example Make server a replica
      #   valkey.replicaof("127.0.0.1", 6379)
      #     # => "OK"
      # @example Promote to master
      #   valkey.replicaof("NO", "ONE")
      #     # => "OK"
      #
      # @param [String] host - the master host (use "NO" with "ONE" to promote to master)
      # @param [String, Integer] port - the master port (use "ONE" with "NO" to promote to master)
      #
      # @return [String] "OK"
      #
      # @see https://valkey.io/commands/replicaof/
      def replicaof(host, port)
        send_command(RequestType::REPLICA_OF, [host, port.to_s])
      end

      # Internal command used in cluster mode for key migration with ASKING flag.
      #
      # @example Restore a key with ASKING
      #   valkey.restore_asking("mykey", 0, serialized_data)
      #     # => "OK"
      # @example Restore with replace
      #   valkey.restore_asking("mykey", 0, serialized_data, replace: true)
      #     # => "OK"
      #
      # @param [String] key - the key to restore
      # @param [Integer] ttl - time to live in milliseconds (0 for no expiry)
      # @param [String] serialized_value - the serialized value from DUMP
      # @param [Boolean] replace - replace an existing key
      # @param [Boolean] absttl - interpret ttl as an absolute timestamp
      # @param [Integer, nil] idletime - idle time in seconds
      # @param [Integer, nil] freq - LFU frequency
      #
      # @return [String] "OK"
      #
      # @see https://valkey.io/commands/restore-asking/
      def restore_asking(key, ttl, serialized_value, replace: false, absttl: false, idletime: nil, freq: nil)
        args = [key, ttl.to_s, serialized_value]
        args << "REPLACE" if replace
        args << "ABSTTL" if absttl
        args << "IDLETIME" << idletime.to_s if idletime
        args << "FREQ" << freq.to_s if freq
        send_command(RequestType::RESTORE_ASKING, args)
      end

      # Return the role of the instance in the context of replication.
      #
      # @example Get role on master
      #   valkey.role
      #     # => ["master", 3129659, [["127.0.0.1", "6380", "3129659"]]]
      # @example Get role on replica
      #   valkey.role
      #     # => ["slave", "127.0.0.1", 6379, "connected", 3129659]
      #
      # @return [Array] role information
      #   - For master: ["master", replication_offset, [replica1, replica2, ...]]
      #   - For replica: ["slave", master_host, master_port, replication_state, replication_offset]
      #
      # @see https://valkey.io/commands/role/
      def role
        send_command(RequestType::ROLE)
      end

      # Swap two databases.
      #
      # @example Swap database 0 and 1
      #   valkey.swapdb(0, 1)
      #     # => "OK"
      #
      # @param [Integer] index1 - first database index
      # @param [Integer] index2 - second database index
      #
      # @return [String] "OK"
      #
      # @see https://valkey.io/commands/swapdb/
      def swapdb(index1, index2)
        send_command(RequestType::SWAP_DB, [index1.to_s, index2.to_s])
      end

      # Return a human-readable latency analysis report.
      #
      # @example
      #   valkey.latency_doctor
      #     # => "Dave, I observed latency events in this Redis instance..."
      #
      # @return [String] human-readable latency analysis
      #
      # @see https://valkey.io/commands/latency-doctor/
      def latency_doctor
        send_command(RequestType::LATENCY_DOCTOR)
      end

      # Return an ASCII-art graph of the latency samples for the specified event.
      #
      # @example
      #   valkey.latency_graph("command")
      #     # => "command - high 500 ms, low 501 ms (all time high 500 ms)\n..."
      #
      # @param [String] event - the event name to graph
      #
      # @return [String] ASCII-art graph of latency samples
      #
      # @see https://valkey.io/commands/latency-graph/
      def latency_graph(event)
        send_command(RequestType::LATENCY_GRAPH, [event])
      end

      # Return a latency histogram for the specified commands.
      #
      # @example Get histogram for all commands
      #   valkey.latency_histogram
      #     # => {"set" => {"calls" => 150, "histogram_usec" => {1 => 100, 2 => 150}}, ...}
      # @example Get histogram for specific commands
      #   valkey.latency_histogram("SET", "GET")
      #     # => {"set" => {"calls" => 150, ...}, "get" => {"calls" => 200, ...}}
      #
      # @param [Array<String>] commands - optional command names to get histograms for
      #
      # @return [Hash, Array] histograms keyed by lowercase command name (a flat Array on a RESP2
      #   connection)
      #
      # @see https://valkey.io/commands/latency-histogram/
      def latency_histogram(*commands)
        args = commands.empty? ? [] : commands
        send_command(RequestType::LATENCY_HISTOGRAM, args)
      end

      # Return the latency time series for the specified event.
      #
      # @example
      #   valkey.latency_history("command")
      #     # => [[1234567890, 100], [1234567891, 150], ...]
      #
      # @param [String] event - the event name to get history for
      #
      # @return [Array] array of [timestamp, latency] pairs
      #
      # @see https://valkey.io/commands/latency-history/
      def latency_history(event)
        send_command(RequestType::LATENCY_HISTORY, [event])
      end

      # Return the latest latency samples for all events.
      #
      # @example
      #   valkey.latency_latest
      #     # => [["command", 1234567890, 100, 200], ["fast-command", 1234567891, 50, 100]]
      #
      # @return [Array] array of event information arrays
      #   Each entry is [event_name, timestamp, latest_latency, max_latency]
      #
      # @see https://valkey.io/commands/latency-latest/
      def latency_latest
        send_command(RequestType::LATENCY_LATEST)
      end

      # Reset latency data for all events or specific events.
      #
      # @example Reset all latency data
      #   valkey.latency_reset
      #     # => 3
      # @example Reset specific events
      #   valkey.latency_reset("command", "fast-command")
      #     # => 2
      #
      # @param [Array<String>] events - optional event names to reset
      #   If no events are specified, resets all latency data
      #
      # @return [Integer] number of events reset
      #
      # @see https://valkey.io/commands/latency-reset/
      def latency_reset(*events)
        args = events.empty? ? [] : events
        send_command(RequestType::LATENCY_RESET, args)
      end

      # Return a human-readable memory problems report.
      #
      # @example
      #   valkey.memory_doctor
      #     # => "Hi Sam, this is the Valkey memory doctor..."
      #
      # @return [String] human-readable memory analysis report
      #
      # @see https://valkey.io/commands/memory-doctor/
      def memory_doctor
        send_command(RequestType::MEMORY_DOCTOR)
      end

      # Return memory allocator statistics.
      #
      # @example
      #   valkey.memory_malloc_stats
      #     # => "___ Begin jemalloc statistics ___..."
      #
      # @return [String] memory allocator statistics
      #
      # @see https://valkey.io/commands/memory-malloc-stats/
      def memory_malloc_stats
        send_command(RequestType::MEMORY_MALLOC_STATS)
      end

      # Ask the allocator to release memory back to the operating system.
      #
      # @example
      #   valkey.memory_purge
      #     # => "OK"
      #
      # @return [String] "OK"
      #
      # @see https://valkey.io/commands/memory-purge/
      def memory_purge
        send_command(RequestType::MEMORY_PURGE)
      end

      # Return memory usage statistics.
      #
      # @example
      #   valkey.memory_stats
      #     # => {"peak.allocated" => "1048576", "total.allocated" => "524288", ...}
      #
      # @return [Hash] memory usage statistics
      #
      # @see https://valkey.io/commands/memory-stats/
      def memory_stats
        send_command(RequestType::MEMORY_STATS) do |reply|
          if reply.is_a?(Array)
            Hash[*reply]
          else
            reply
          end
        end
      end

      # Return the memory usage in bytes of a key and its value.
      #
      # @example Get memory usage for a key
      #   valkey.memory_usage("mykey")
      #     # => 1024
      # @example Get memory usage with custom samples
      #   valkey.memory_usage("mykey", samples: 10)
      #     # => 2048
      #
      # @param [String] key - the key to check
      # @param [Integer, nil] samples - number of samples for nested data structures
      #
      # @return [Integer, nil] memory usage in bytes, or nil if key doesn't exist
      #
      # @see https://valkey.io/commands/memory-usage/
      def memory_usage(key, samples: nil)
        args = [key]
        args << "SAMPLES" << samples.to_s if samples
        send_command(RequestType::MEMORY_USAGE, args)
      end

      # Send a generic COMMAND subcommand.
      #
      # @example
      #   command(:count)                    # => 234
      #   command(:list)                     # => ["GET", "SET", ...]
      #   command(:info, "GET", "SET")       # => [[...], [...]]
      #
      # @param [Symbol, String] subcommand - The COMMAND subcommand to run, e.g. :count, :docs, :info, :list
      # @param [Array] args - Arguments for the subcommand
      #
      # @return [Object] Depends on subcommand
      def command(subcommand, *args)
        send("command_#{subcommand.to_s.downcase}", *args)
      end

      # Return details about every Redis command.
      #
      # @example
      #   valkey.command
      #     # => [["GET", 2, ["readonly", "fast"], 1, 1, 1], ...]
      #
      # @return [Array] array of command information arrays
      #
      # @see https://valkey.io/commands/command/
      def command_
        send_command(RequestType::COMMAND_)
      end

      # Return the total number of commands in the server.
      #
      # @example
      #   valkey.command_count
      #     # => 234
      #
      # @return [Integer] total number of commands
      #
      # @see https://valkey.io/commands/command-count/
      def command_count
        send_command(RequestType::COMMAND_COUNT)
      end

      # Return documentary information about one or more commands.
      #
      # @example Get docs for specific commands
      #   valkey.command_docs("GET", "SET")
      #     # => {"get" => {"summary" => "...", "since" => "1.0.0", ...}, "set" => {...}}
      # @example Get docs for all commands
      #   valkey.command_docs
      #     # => {"get" => {"summary" => "...", ...}, ...}
      #
      # @param [Array<String>] commands - command names to get documentation for
      #
      # @return [Hash{String => Hash}, Array] docs keyed by lowercase command name (on a RESP2
      #   connection, an Array alternating command names and doc Hashes)
      #
      # @see https://valkey.io/commands/command-docs/
      def command_docs(*commands)
        args = commands.empty? ? [] : commands
        send_command(RequestType::COMMAND_DOCS, args) do |reply|
          if reply.is_a?(Array)
            # Convert array of arrays to array of hashes
            reply.map do |cmd_doc|
              if cmd_doc.is_a?(Array)
                Hash[*cmd_doc]
              else
                cmd_doc
              end
            end
          else
            reply
          end
        end
      end

      # Extract keys from a full Redis command.
      #
      # @example
      #   valkey.command_get_keys("GET", "mykey")
      #     # => [0]
      #   valkey.command_get_keys("MSET", "key1", "val1", "key2", "val2")
      #     # => [0, 2]
      #
      # @param [String, Array<String>] command - the command and its arguments
      #
      # @return [Array] array of key positions
      #
      # @see https://valkey.io/commands/command-getkeys/
      def command_get_keys(*command)
        send_command(RequestType::COMMAND_GET_KEYS, command)
      end

      # Extract keys and their flags from a full Redis command.
      #
      # @example
      #   valkey.command_get_keys_and_flags("GET", "mykey")
      #     # => [[0, ["RW", "access"]], ...]
      #
      # @param [String, Array<String>] command - the command and its arguments
      #
      # @return [Array] array of [key_position, flags] pairs
      #
      # @see https://valkey.io/commands/command-getkeysandflags/
      def command_get_keys_and_flags(*command)
        send_command(RequestType::COMMAND_GET_KEYS_AND_FLAGS, command)
      end

      # Return information about one or more commands.
      #
      # @example Get info for specific commands
      #   valkey.command_info("GET", "SET")
      #     # => [[...], [...]]
      # @example Get info for all commands
      #   valkey.command_info
      #     # => [[...], ...]
      #
      # @param [Array<String>] commands - command names to get information for
      #
      # @return [Array] array of command information arrays
      #
      # @see https://valkey.io/commands/command-info/
      def command_info(*commands)
        args = commands.empty? ? [] : commands
        send_command(RequestType::COMMAND_INFO, args)
      end

      # Return an array of command names.
      #
      # @example Get all commands
      #   valkey.command_list
      #     # => ["GET", "SET", "DEL", ...]
      # @example Filter by module with pattern
      #   valkey.command_list(filterby: "json", pattern: "json.*")
      #     # => ["json.get", "json.set", ...]
      # @example Filter by ACL category
      #   valkey.command_list(aclcat: "read")
      #     # => ["GET", "MGET", ...]
      #
      # @param [String, nil] filterby - module name to filter by
      # @param [String, nil] aclcat - ACL category to filter by
      # @param [String, nil] pattern - pattern to match with filterby
      #
      # @return [Array<String>] array of command names
      #
      # @see https://valkey.io/commands/command-list/
      def command_list(filterby: nil, aclcat: nil, pattern: nil)
        args = []
        if aclcat
          args << "FILTERBY" << "ACLCAT" << aclcat
        elsif filterby && pattern
          args << "FILTERBY" << filterby << pattern
        end
        send_command(RequestType::COMMAND_LIST, args)
      end
    end
  end
end
