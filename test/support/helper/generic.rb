# frozen_string_literal: true

module Helper
  module Generic
    include Helper

    attr_reader :log, :valkey

    alias r valkey

    # Credentials used by the auth helpers (with_acl / with_default_user_password).
    AUTH_TEST_PASSWORD = "mysecret"
    ACL_TEST_USERNAME = "johndoe"

    def run
      if respond_to?(:around)
        around { super }
      else
        super
      end
    end

    def silent
      verbose = $VERBOSE
      $VERBOSE = false

      begin
        yield
      ensure
        $VERBOSE = verbose
      end
    end

    def setup
      @valkey = init _new_client

      # Run GC to make sure orphaned connections are closed.
      GC.start
      super
    end

    def teardown
      valkey&.close
      super
    end

    def assert_in_range(range, value)
      assert range.include?(value), "expected #{value} to be in #{range.inspect}"
    end

    # PUBSUB NUMSUB replies are returned unconverted, so the shape follows the connection: a Hash in
    # cluster mode and on RESP3, a flat [channel, count, ...] Array on a standalone RESP2 connection.
    # Normalize before comparing so one expectation covers every suite.
    def assert_numsub(expected, actual)
      actual = actual.each_slice(2).to_h unless actual.is_a?(Hash)
      assert_equal expected, actual
    end

    def target_version(target)
      if version < target
        skip("Requires Valkey > #{target}") if respond_to?(:skip)
        return
      end

      yield if block_given?
    end

    def keys(pattern = "*")
      list = []

      loop do
        cursor, keys = r.scan(0, match: pattern, count: 100)
        list.concat(keys)
        break if cursor == "0"
      end

      list
    end

    def all_keys
      keys.sort
    end

    def with_db(index)
      r.select(index)
      yield
    end

    def omit_version(min_ver)
      skip("Requires Valkey > #{min_ver}") if version < min_ver
    end

    def version
      info = valkey.info
      ver = info["valkey_version"] || info["redis_version"]
      unless Version.parseable?(ver)
        raise "Could not determine a usable server version from INFO " \
              "(got: #{ver.inspect})"
      end

      Version.new(ver)
    end

    def with_acl
      admin = _new_client
      # glide-core runs INFO (and CLIENT) during the connection handshake, so the
      # ACL user must be granted those even though the test only exercises PING/SET.
      # This mirrors the python reference grant (+ping +info +client +cluster ...);
      # +set is intentionally withheld so the disallowed-command test still fails.
      admin.acl("SETUSER", ACL_TEST_USERNAME, "on",
                "+ping", "+select", "+command", "+info", "+client",
                "+cluster|slots", "+cluster|nodes", "+readonly",
                ">#{AUTH_TEST_PASSWORD}")
      yield(ACL_TEST_USERNAME, AUTH_TEST_PASSWORD)
    ensure
      admin&.close
      delete_acl_user(ACL_TEST_USERNAME)
    end

    # Remove the ACL test user. Mirrors restore_default_user_nopass: run the
    # cleanup from a fresh privileged (default / no-password) connection rather
    # than as `johndoe` (which lacks +acl) or via a possibly-stale `admin`.
    def delete_acl_user(username)
      client = _new_client
      client.acl("DELUSER", username)
    rescue Valkey::BaseError => error
      warn "[auth-helper] could not delete ACL user `#{username}`: #{error.class}: #{error.message}"
    ensure
      client&.close
    end

    def with_default_user_password(password: AUTH_TEST_PASSWORD)
      client = _new_client
      client.acl("SETUSER", "default", ">#{password}")
      yield("default", password)
    ensure
      client&.close
      restore_default_user_nopass(password)
    end

    def restore_default_user_nopass(password = AUTH_TEST_PASSWORD)
      client = _new_client(password: password)
      client.acl("SETUSER", "default", "nopass")
    rescue Valkey::BaseError => error
      warn "[auth-helper] could not reset `default` user to nopass: #{error.class}: #{error.message}"
    ensure
      client&.close
    end
  end
end
