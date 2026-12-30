# frozen_string_literal: true

require "minitest/autorun"
require "valkey/errors"
require "valkey/request_type"
require "valkey/route"
require "valkey/commands/function_commands"

# Unit tests for function command request construction.
class TestFunctionCommandsUnit < Minitest::Test
  # Minimal command receiver that records dispatched requests.
  class FakeClient
    include Valkey::Commands::FunctionCommands

    attr_reader :captured_type, :captured_arguments, :captured_route

    def initialize(reply: nil, error: nil)
      @reply = reply
      @error = error
    end

    def send_command(request_type, command_arguments = [], route: nil)
      @captured_type = request_type
      @captured_arguments = command_arguments
      @captured_route = route
      raise @error if @error

      @reply
    end
  end

  FUNCTION_NAME = "myfunc"
  FUNCTION_ARGUMENTS = ["text", "\x00\xFF".b].freeze
  KEYS_COUNT = 0

  def test_fcall_ro_route
    assert_keyless_call(:fcall_ro_route, Valkey::RequestType::FCALL_READ_ONLY)
  end

  def test_fcall_route
    assert_keyless_call(:fcall_route, Valkey::RequestType::FCALL)
  end

  private

  def assert_keyless_call(method_name, expected_type)
    client = FakeClient.new(reply: "reply")
    route = Valkey::Route.all_primaries

    assert_equal "reply", client.public_send(method_name, FUNCTION_NAME, arguments: FUNCTION_ARGUMENTS, route: route)
    assert_equal expected_type, client.captured_type
    assert_equal [FUNCTION_NAME, KEYS_COUNT, *FUNCTION_ARGUMENTS], client.captured_arguments
    assert_same route, client.captured_route

    client.public_send(method_name, FUNCTION_NAME)
    assert_equal [FUNCTION_NAME, KEYS_COUNT], client.captured_arguments
    assert_nil client.captured_route

    error = Valkey::CommandError.new("error")
    raised_error = assert_raises(Valkey::CommandError) do
      FakeClient.new(error: error).public_send(method_name, FUNCTION_NAME)
    end
    assert_same error, raised_error
  end
end
