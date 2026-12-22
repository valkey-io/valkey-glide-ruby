# frozen_string_literal: true

require "test_helper"

# Unit tests for Bindings::CmdInfo, the batch command struct passed to glide-ffi.
# The layout includes the trailing `route_info` pointer that valkey-glide#7879 adds to the
# glide-ffi `CmdInfo` struct; a core without it reads only the fields before it.
# These do not require a running server — they test the Ruby layer only.
class TestCmdInfoLayoutUnit < Minitest::Test
  # Raised by the stubbed FFI call so the batch stops before converting a response.
  class BatchReached < StandardError; end

  def test_layout_includes_trailing_route_info
    skip "the CmdInfo layout is pinned for 64-bit targets" unless FFI::Platform::ADDRESS_SIZE == 64

    assert_equal 40, Valkey::Bindings::CmdInfo.size
    assert_equal 8, Valkey::Bindings::CmdInfo.offset_of(:args)
    assert_equal 16, Valkey::Bindings::CmdInfo.offset_of(:arg_count)
    assert_equal 24, Valkey::Bindings::CmdInfo.offset_of(:args_len)
    assert_equal 32, Valkey::Bindings::CmdInfo.offset_of(:route_info)
  end

  def test_batch_commands_are_sent_without_a_route
    commands = [[Valkey::RequestType::SET, %w[foo bar], nil], [Valkey::RequestType::GET, ["foo"], nil]]
    route_infos = []

    Valkey::Bindings.stub(:batch, lambda { |_conn, _index, batch_info, *|
      cmd_ptrs = batch_info[:cmds]
      batch_info[:cmd_count].times do |index|
        route_infos << Valkey::Bindings::CmdInfo.new(cmd_ptrs.get_pointer(index * FFI.type_size(:pointer)))[:route_info]
      end
      raise BatchReached
    }) do
      assert_raises(BatchReached) { client.send(:send_batch_commands, commands) }
    end

    assert_equal commands.size, route_infos.size
    assert route_infos.all?(&:null?), "every CmdInfo must have a null route_info"
  end

  private

  def client
    client = Valkey.allocate
    client.instance_variable_set(:@connection, FFI::Pointer.new(1))
    client.instance_variable_set(:@close_lock, Mutex.new)
    client.instance_variable_set(:@pid, Process.pid)
    client
  end
end
