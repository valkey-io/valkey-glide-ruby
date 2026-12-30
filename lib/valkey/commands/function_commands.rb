# frozen_string_literal: true

class Valkey
  module Commands
    # This module contains commands related to Valkey Functions.
    #
    # @see https://valkey.io/commands/#scripting
    module FunctionCommands
      # Delete a library and all its functions.
      #
      # @example Delete a library
      #   valkey.function_delete("mylib")
      #     # => "OK"
      #
      # @param [String] library_name - the library name to delete
      # @param [Valkey::Route, nil] route - cluster routing.
      #
      # @return [String] "OK"
      #
      # @see https://valkey.io/commands/function-delete/
      def function_delete(library_name, route: nil)
        send_command(RequestType::FUNCTION_DELETE, [library_name], route: route)
      end

      # Return the serialized payload of loaded libraries.
      #
      # @example Dump all libraries
      #   valkey.function_dump
      #     # => <binary string>
      #
      # @param [Valkey::Route, nil] route - cluster routing. A multi-node route returns a `Hash` of
      #   `"host:port" => String`.
      #
      # @return [String, Hash{String => String}] the serialized payload
      #
      # @see https://valkey.io/commands/function-dump/
      def function_dump(route: nil)
        send_command(RequestType::FUNCTION_DUMP, [], route: route)
      end

      # Delete all libraries.
      #
      # @example Flush all libraries
      #   valkey.function_flush
      #     # => "OK"
      # @example Flush all libraries asynchronously
      #   valkey.function_flush(async: true)
      #     # => "OK"
      # @example Flush all libraries synchronously
      #   valkey.function_flush(sync: true)
      #     # => "OK"
      #
      # @param [Boolean] async - flush asynchronously
      # @param [Boolean] sync - flush synchronously
      # @param [Valkey::Route, nil] route - cluster routing.
      #
      # @return [String] "OK"
      #
      # @see https://valkey.io/commands/function-flush/
      def function_flush(async: false, sync: false, route: nil)
        args = []

        if async
          args << "ASYNC"
        elsif sync
          args << "SYNC"
        end

        send_command(RequestType::FUNCTION_FLUSH, args, route: route)
      end

      # Kill a function that is currently executing.
      #
      # @example Kill a running function
      #   valkey.function_kill
      #     # => "OK"
      #
      # @param [Valkey::Route, nil] route - cluster routing.
      #
      # @return [String] "OK"
      #
      # @see https://valkey.io/commands/function-kill/
      def function_kill(route: nil)
        send_command(RequestType::FUNCTION_KILL, [], route: route)
      end

      # Return information about the functions and libraries.
      #
      # @example List all libraries
      #   valkey.function_list
      #     # => [{"library_name" => "mylib", "engine" => "LUA", ...}]
      # @example List libraries matching a pattern
      #   valkey.function_list(library_name: "mylib*")
      #     # => [{"library_name" => "mylib", ...}]
      # @example List libraries with code
      #   valkey.function_list(with_code: true)
      #     # => [{"library_name" => "mylib", "library_code" => "...", ...}]
      #
      # @param [String] library_name - filter by library name pattern
      # @param [Boolean] with_code - include the library code in the response
      # @param [Valkey::Route, nil] route - cluster routing. Default is a single random node.
      #   A multi-node route returns a `Hash` of `"host:port" => Array<Hash>`.
      #
      # @return [Array<Hash>, Hash{String => Array<Hash>}] array of library information
      #
      # @see https://valkey.io/commands/function-list/
      def function_list(library_name: nil, with_code: false, route: nil)
        args = []

        if library_name
          args << "LIBRARYNAME"
          args << library_name
        end

        args << "WITHCODE" if with_code

        send_command(RequestType::FUNCTION_LIST, args, route: route)
      end

      # Load a library to Valkey.
      #
      # @example Load a library
      #   code = "#!lua name=mylib\nvalkey.register_function('myfunc', function(keys, args) return args[1] end)"
      #   valkey.function_load(code)
      #     # => "mylib"
      # @example Load a library, replacing if exists
      #   valkey.function_load(code, replace: true)
      #     # => "mylib"
      #
      # @param [String] function_code - the source code
      # @param [Boolean] replace - replace the library if it exists
      # @param [Valkey::Route, nil] route - cluster routing.
      #
      # @return [String] the library name that was loaded
      #
      # @see https://valkey.io/commands/function-load/
      def function_load(function_code, replace: false, route: nil)
        args = []
        args << "REPLACE" if replace
        args << function_code

        send_command(RequestType::FUNCTION_LOAD, args, route: route)
      end

      # Restore libraries from a payload.
      #
      # @example Restore libraries
      #   payload = valkey.function_dump
      #   valkey.function_restore(payload)
      #     # => "OK"
      # @example Restore libraries with FLUSH policy
      #   valkey.function_restore(payload, policy: "FLUSH")
      #     # => "OK"
      # @example Restore libraries with APPEND policy
      #   valkey.function_restore(payload, policy: "APPEND")
      #     # => "OK"
      # @example Restore libraries with REPLACE policy
      #   valkey.function_restore(payload, policy: "REPLACE")
      #     # => "OK"
      #
      # @param [String] serialized_value - the serialized payload from FUNCTION DUMP
      # @param [String] policy - the restore policy: "FLUSH", "APPEND", or "REPLACE"
      # @param [Valkey::Route, nil] route - cluster routing.
      #
      # @return [String] "OK"
      #
      # @see https://valkey.io/commands/function-restore/
      def function_restore(serialized_value, policy: nil, route: nil)
        args = [serialized_value]

        args << policy.to_s.upcase if policy

        send_command(RequestType::FUNCTION_RESTORE, args, route: route)
      end

      # Return information about the function that's currently running.
      #
      # @example Get function stats
      #   valkey.function_stats
      #     # => {"127.0.0.1:6379" => {"running_script" => nil, "engines" => {...}}}
      #
      # @param [Valkey::Route, nil] route - cluster routing. On cluster the default is all nodes, so the
      #   reply is keyed by `"host:port"` even with no route. A single-node route returns that node's
      #   stats directly, without the `"host:port"` key.
      #
      # @return [Hash{String => Hash}, Hash] a Hash keyed by `"host:port"`, or one node's stats.
      #
      # @see https://valkey.io/commands/function-stats/
      def function_stats(route: nil)
        send_command(RequestType::FUNCTION_STATS, [], route: route)
      end

      # Invoke a function.
      #
      # @example Call a function
      #   valkey.fcall("myfunc", keys: ["key1"], arguments: ["arg1"])
      #     # => <function result>
      # @example Call a function without keys
      #   valkey.fcall("myfunc", arguments: ["arg1", "arg2"])
      #     # => <function result>
      #
      # @param [String] function - the function name
      # @param [Array<String>] keys - the keys to pass to the function
      # @param [Array<String>] arguments - the arguments to pass to the function
      #
      # @return [Object] the function result
      #
      # @see https://valkey.io/commands/fcall/
      def fcall(function, keys: [], arguments: [])
        command_args = [function, keys.size] + keys + arguments
        send_command(RequestType::FCALL, command_args)
      end

      # Invoke a function without keys on the cluster nodes that the route selects.
      #
      # @example Call a function on the primary node of a slot
      #   valkey.fcall_route("myfunc", arguments: ["arg1"], route: Valkey::Route.slot_id(0))
      #     # => <function result>
      # @example Call a function on all primary nodes
      #   valkey.fcall_route("myfunc", route: Valkey::Route.all_primaries)
      #     # => {"127.0.0.1:7000" => <function result>, ...}
      #
      # @param [String] function - the function name
      # @param [Array<String>] arguments - the arguments to pass to the function. Do not pass key names.
      # @param [Valkey::Route, nil] route - cluster routing. Default is a single random node, which can be a
      #   replica. For a function that writes data, use a route to primary nodes. A multi-node route returns
      #   a `Hash` of `"host:port" => Object`.
      #
      # @return [Object, Hash{String => Object}] the function result
      #
      # @see https://valkey.io/commands/fcall/
      def fcall_route(function, arguments: [], route: nil)
        send_command(RequestType::FCALL, [function, 0] + arguments, route: route)
      end

      # Invoke a read-only function.
      #
      # @example Call a read-only function
      #   valkey.fcall_ro("myfunc", keys: ["key1"], arguments: ["arg1"])
      #     # => <function result>
      #
      # @param [String] function - the function name
      # @param [Array<String>] keys - the keys to pass to the function
      # @param [Array<String>] arguments - the arguments to pass to the function
      #
      # @return [Object] the function result
      #
      # @see https://valkey.io/commands/fcall_ro/
      def fcall_ro(function, keys: [], arguments: [])
        command_args = [function, keys.size] + keys + arguments
        send_command(RequestType::FCALL_READ_ONLY, command_args)
      end

      # Invoke a read-only function without keys on the cluster nodes that the route selects.
      #
      # @example Call a read-only function on a random node
      #   valkey.fcall_ro_route("myfunc", arguments: ["arg1"], route: Valkey::Route.random)
      #     # => <function result>
      # @example Call a read-only function on all nodes
      #   valkey.fcall_ro_route("myfunc", route: Valkey::Route.all_nodes)
      #     # => {"127.0.0.1:7000" => <function result>, ...}
      #
      # @param [String] function - the function name
      # @param [Array<String>] arguments - the arguments to pass to the function. Do not pass key names.
      # @param [Valkey::Route, nil] route - cluster routing. Default is a single random node.
      #   A multi-node route returns a `Hash` of `"host:port" => Object`.
      #
      # @return [Object, Hash{String => Object}] the function result
      #
      # @see https://valkey.io/commands/fcall_ro/
      def fcall_ro_route(function, arguments: [], route: nil)
        send_command(RequestType::FCALL_READ_ONLY, [function, 0] + arguments, route: route)
      end

      # Control function registry (convenience method).
      #
      # @example Delete a library
      #   valkey.function(:delete, "mylib")
      #     # => "OK"
      # @example Dump all libraries
      #   valkey.function(:dump)
      #     # => <binary string>
      # @example Flush all libraries
      #   valkey.function(:flush)
      #     # => "OK"
      # @example Kill a running function
      #   valkey.function(:kill)
      #     # => "OK"
      # @example List all libraries
      #   valkey.function(:list)
      #     # => [...]
      # @example Load a library
      #   valkey.function(:load, code)
      #     # => "mylib"
      # @example Restore libraries
      #   valkey.function(:restore, payload)
      #     # => "OK"
      # @example Get function stats
      #   valkey.function(:stats)
      #     # => {...}
      #
      # @param [String, Symbol] subcommand - the subcommand (delete, dump, flush, kill, list, load, restore, stats)
      # @param [Array] args - arguments for the subcommand
      # @param [Hash] options - options for the subcommand
      #
      # @return [Object] depends on subcommand
      def function(subcommand, *args, **options)
        subcommand = subcommand.to_s.downcase

        if args.empty? && options.empty?
          send("function_#{subcommand}")
        elsif options.empty?
          send("function_#{subcommand}", *args)
        else
          send("function_#{subcommand}", *args, **options)
        end
      end
    end
  end
end
