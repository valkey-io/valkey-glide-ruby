# frozen_string_literal: true

require "timeout"

# Integration test for the standalone FAILOVER command.
# NOTE: FAILOVER is a standalone-only command.
module ValkeyTests
  module FailoverCommands
    FAILOVER_TIMEOUT_MS = 10_000

    # Wall-clock backstop, above the wait_for_role? budget (60 * 0.5s = 30s).
    FAILOVER_TEST_DEADLINE = 45

    # should return "OK" and flip the connected primary's role to slave once
    # the coordinated failover to its replica completes.
    def test_failover_promotes_replica_and_returns_ok
      with_standalone_replica do |primary|
        Timeout.timeout(FAILOVER_TEST_DEADLINE) do
          assert_equal "master", primary.info("replication")["role"]

          # FAILOVER's TIMEOUT bounds the wait server-side; without it the wait is
          # "infinite" and the blocking command never returns. See
          # https://valkey.io/commands/failover/
          assert_equal "OK", primary.failover(timeout: FAILOVER_TIMEOUT_MS)

          assert wait_for_role?(primary, "slave"),
                 "timed out waiting for the primary to become a replica (role:slave)"
        end
      end
    rescue Timeout::Error
      flunk("failover did not complete within #{FAILOVER_TEST_DEADLINE}s " \
            "(client likely hanged during the role transition)")
    end

    # should raise a error when ABORT is requested but no failover is
    # currently in progress
    def test_failover_abort_with_no_failover_in_progress_raises
      assert_raises(Valkey::CommandError) { r.failover(abort: true) }
    end

    private

    # Start a standalone primary with one replica and yields a
    # client connected to the primary. Cleans up afterward.
    def with_standalone_replica
      cluster = Valkey::TestCluster.new(
        cluster_mode: false,
        shard_count: 1,
        replica_count: 1
      )
      primary_addr = cluster.addresses.first
      client = Valkey.new(host: primary_addr[:host], port: primary_addr[:port], timeout: 5.0)
      yield(client)
    rescue Valkey::TestCluster::PythonNotFoundError, Valkey::TestCluster::ScriptNotFoundError => error
      skip("requires python3 + valkey-glide submodule for replica setup: #{error.message}")
    ensure
      client&.close
      cluster&.close
    end

    # Polls INFO REPLICATION until role matches (or times out).
    def wait_for_role?(client, role, attempts: 60, interval: 0.5)
      attempts.times do
        return true if client.info("replication")["role"] == role

        sleep(interval)
      end
      false
    end
  end
end
