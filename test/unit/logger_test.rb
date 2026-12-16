# frozen_string_literal: true

require "test_helper"
require "open3"
require "timeout"
require "tmpdir"

class TestLogger < Minitest::Test
  Logger = Valkey::Logger
  Bindings = Valkey::Bindings

  NATIVE_ERROR = "native boom"
  LOG_IDENTIFIER = "my-app"
  LOG_MESSAGE = "hello"
  ACCENTED_TEXT = "café"
  BINARY_HIGH_BYTES = "ok\xFF".b
  BINARY_ACCENTED_BYTES = "bad \xC3\xA9".b
  UTF8_BACKTRACE_FRAMES = ["/tmp/josé/a.rb:1:in 'first'", "/tmp/josé/b.rb:2:in 'second'"].freeze
  BINARY_BACKTRACE_FRAME = "/tmp/caf\xE9/a.rb:1:in 'first'".b
  ASCII_BACKTRACE_FRAME = "/tmp/b.rb:2:in 'second'"
  UTF8_ERROR_MESSAGE = "josé failed"
  LATIN1_ERROR_CLASS = const_set("CaféError".encode(Encoding::ISO_8859_1), Class.new(RuntimeError))
  REPLACEMENT_CHARACTER = "\uFFFD"
  UNREADABLE_RESULT = "unreadable"
  LEVEL_NAMES = Logger::LEVELS.keys.freeze
  SMOKE_TIMEOUT_MESSAGE = "smoke script failed"
  LIB_DIR = File.expand_path("../../lib", __dir__)

  SMOKE_SCRIPT = <<~RUBY
    require "valkey"
    bindings = Valkey::Bindings
    level_pointer = FFI::MemoryPointer.new(:int)
    level_pointer.write_int(bindings::LogLevel[:off])
    results = [
      bindings.logger_init(level_pointer, nil),
      bindings.glide_log(:error, FFI::MemoryPointer.from_string("smoke"), FFI::MemoryPointer.from_string("message"))
    ]
    results.each do |result_pointer|
      raise "null result" if result_pointer.null?
      result = bindings::LogResult.new(result_pointer)
      raise "native error" unless result[:log_error].null?
      raise "unexpected level" if result[:level] != :off && result_pointer == results.first
      bindings.free_log_result(result_pointer)
    end
  RUBY

  def setup
    Logger.reset_state!
    @init_calls = []
    @log_calls = []
    @returned = []
    @freed = []
    @buffers = []
  end

  def teardown
    Logger.reset_state!
  end

  # ---------------------------------------------------------------------------
  # Helpers
  # ---------------------------------------------------------------------------

  def native_result(error: nil, level: :warn)
    result_pointer = FFI::MemoryPointer.new(Bindings::LogResult.size)
    result = Bindings::LogResult.new(result_pointer)
    if error
      @buffers << FFI::MemoryPointer.from_string(error)
      result[:log_error] = @buffers.last
    end
    result[:level] = level
    @returned << result_pointer
    result_pointer
  end

  def default_init(level_value, _file_name)
    level_name = level_value ? LEVEL_NAMES.fetch(level_value) : Logger::DEFAULT_LEVEL
    native_result(level: level_name)
  end

  def default_log(*)
    native_result
  end

  # Replaces the native calls with recorders. The log handler also receives the original FFI pointers.
  def with_native(init: method(:default_init), log: method(:default_log), &block)
    init_stub = lambda do |level_pointer, file_pointer|
      level_value = level_pointer&.read_int
      file_name = file_pointer&.read_string
      @init_calls << [level_value, file_name]
      init.call(level_value, file_name)
    end
    log_stub = lambda do |level, identifier_pointer, message_pointer|
      call = [level, identifier_pointer.read_string, message_pointer.read_string]
      @log_calls << call
      log.call(level, identifier_pointer, message_pointer)
    end
    free_stub = ->(result_pointer) { @freed << result_pointer }

    Bindings.stub(:logger_init, init_stub) do
      Bindings.stub(:glide_log, log_stub) do
        Bindings.stub(:free_log_result, free_stub, &block)
      end
    end
  end

  # Configures :info, logs one :info message, and returns what Logger.log returned.
  def log_at_info(identifier = LOG_IDENTIFIER, message = LOG_MESSAGE, log: method(:default_log), error: nil)
    with_native(log: log) do
      Logger.init(level: :info)
      Logger.log(:info, identifier, message, error: error)
    end
  end

  # Like with_native, but reading any LogResult raises IOError.
  def with_unreadable_results(**native_stubs, &block)
    reader = ->(_pointer) { raise IOError, UNREADABLE_RESULT }
    with_native(**native_stubs) { Bindings::LogResult.stub(:new, reader, &block) }
  end

  def raised_error(message)
    raise message
  rescue RuntimeError => e
    e
  end

  # Asserts one emission without warnings and returns its text, as assert_raises returns the error.
  def assert_logs_with_error(message, error)
    _, stderr = capture_io { log_at_info(LOG_IDENTIFIER, message, error: error) }
    assert_equal 1, @log_calls.size
    assert_empty stderr
    @log_calls.first.last.dup.force_encoding(Encoding::UTF_8)
  end

  def assert_all_returned_freed_once
    assert_equal @returned.map(&:address).sort, @freed.map(&:address).sort
  end

  def assert_each_raises(error_class, values)
    values.each { |value| assert_raises(error_class, "for #{value.inspect}") { yield value } }
  end

  # Holds the first native init call, starts `contenders`, and yields once they are all waiting. Then releases
  # the held call and asserts that every thread finishes.
  def assert_threads_finish_after_held_init(first, *contenders, &while_held)
    entered = Queue.new
    release = Queue.new
    held = false
    init = lambda do |level_value, file_name|
      unless held
        held = true
        entered << :held
        release.pop
      end
      default_init(level_value, file_name)
    end
    with_native(init: init) { run_threads_with_held_init(entered, release, first, contenders, &while_held) }
  end

  # Every wait is bounded and the release happens in ensure, so a failed assertion cannot leave the Logger
  # mutex held for teardown.
  def run_threads_with_held_init(entered, release, first, contenders)
    threads = [Thread.new(&first)]
    Timeout.timeout(TIMEOUT) { entered.pop }
    threads.concat(contenders.map { |contender| Thread.new(&contender) })
    Timeout.timeout(TIMEOUT) { Thread.pass until threads.drop(1).all?(&:stop?) }
    yield
  ensure
    release.close
    threads.each { |thread| assert thread.join(TIMEOUT), "logger configuration did not finish" }
  end

  # ---------------------------------------------------------------------------
  # ABI
  # ---------------------------------------------------------------------------

  def test_log_level_values
    expected = { error: 0, warn: 1, info: 2, debug: 3, trace: 4, off: 5 }

    expected.each { |name, value| assert_equal value, Bindings::LogLevel[name] }
    assert_equal expected, Logger::LEVELS
  end

  def test_log_result_layout
    pointer_size = FFI::Pointer.size

    assert_equal 0, Bindings::LogResult.offset_of(:log_error)
    assert_equal pointer_size, Bindings::LogResult.offset_of(:level)
    assert_equal pointer_size * 2, Bindings::LogResult.size
  end

  def test_default_level
    assert_equal :warn, Logger::DEFAULT_LEVEL
  end

  def test_logger_error_hierarchy
    assert_operator Valkey::LoggerError, :<, Valkey::BaseError
  end

  # ---------------------------------------------------------------------------
  # init / set_logger_config
  # ---------------------------------------------------------------------------

  def test_init
    with_native do
      assert_nil Logger.init(level: :info)
    end

    assert_equal [[Logger::LEVELS[:info], nil]], @init_calls
    assert_predicate Logger, :configured?
    assert_equal :info, Logger.logger_level
    assert_all_returned_freed_once
  end

  def test_init_defaults_pass_null_level_and_file
    with_native { Logger.init }

    assert_equal [[nil, nil]], @init_calls
    assert_equal :warn, Logger.logger_level
  end

  def test_init_with_file_name
    with_native { Logger.init(level: :debug, file_name: "app") }

    assert_equal [[Logger::LEVELS[:debug], "app"]], @init_calls
  end

  def test_init_only_once
    with_native do
      Logger.init(level: :info)
      Logger.init(level: :trace)
    end

    assert_equal 1, @init_calls.size
    assert_equal :info, Logger.logger_level
  end

  def test_init_when_configured_skips_validation
    with_native do
      Logger.init(level: :info)

      assert_nil Logger.init(level: :bogus, file_name: 1)
    end

    assert_equal 1, @init_calls.size
  end

  def test_set_logger_config
    with_native do
      assert_nil Logger.set_logger_config(level: :error)
    end

    assert_equal [[Logger::LEVELS[:error], nil]], @init_calls
    assert_equal :error, Logger.logger_level
    assert_predicate Logger, :configured?
  end

  def test_set_logger_config_always_reconfigures
    with_native do
      Logger.init(level: :info)
      Logger.set_logger_config(level: :trace, file_name: "other")
    end

    assert_equal [[Logger::LEVELS[:info], nil], [Logger::LEVELS[:trace], "other"]], @init_calls
    assert_equal :trace, Logger.logger_level
  end

  def test_set_logger_config_without_level_restores_default
    with_native do
      Logger.init(level: :trace)
      Logger.set_logger_config
    end

    assert_equal [[Logger::LEVELS[:trace], nil], [nil, nil]], @init_calls
    assert_equal :warn, Logger.logger_level
    assert Logger.enabled?(:warn)
    refute Logger.enabled?(:info)
  end

  def test_init_reports_native_level
    with_native(init: ->(*) { native_result(level: :error) }) { Logger.init(level: :trace) }

    assert_equal :error, Logger.logger_level
  end

  def test_init_off_level
    with_native { Logger.init(level: :off) }

    assert_equal :off, Logger.logger_level
  end

  def test_init_null_result
    with_native(init: ->(*) { FFI::Pointer::NULL }) do
      error = assert_raises(Valkey::LoggerError) { Logger.init }

      assert_equal "Logger init received a null pointer", error.message
    end

    refute_predicate Logger, :configured?
    assert_empty @freed
  end

  def test_init_native_error
    with_native(init: ->(*) { native_result(error: NATIVE_ERROR) }) do
      error = assert_raises(Valkey::LoggerError) { Logger.init }

      assert_equal "Logger initialization failed: #{NATIVE_ERROR}", error.message
    end

    refute_predicate Logger, :configured?
    assert_equal :warn, Logger.logger_level
    assert_all_returned_freed_once
  end

  def test_set_logger_config_failure_keeps_previous_state
    failing = ->(*) { native_result(error: NATIVE_ERROR) }
    with_native { Logger.set_logger_config(level: :info) }
    with_native(init: failing) do
      assert_raises(Valkey::LoggerError) { Logger.set_logger_config(level: :trace) }
    end

    assert_predicate Logger, :configured?
    assert_equal :info, Logger.logger_level
    assert_all_returned_freed_once
  end

  def test_failed_init_stays_unconfigured_and_can_retry
    with_native(init: ->(*) { native_result(error: NATIVE_ERROR) }) do
      assert_raises(Valkey::LoggerError) { Logger.init(level: :info) }
    end
    with_native { Logger.init(level: :info) }

    assert_predicate Logger, :configured?
  end

  def test_init_frees_result_when_reading_fails
    result = native_result

    with_unreadable_results(init: ->(*) { result }) { assert_raises(IOError) { Logger.init } }

    assert_all_returned_freed_once
  end

  # ---------------------------------------------------------------------------
  # Argument normalization
  # ---------------------------------------------------------------------------

  def test_level_symbols
    LEVEL_NAMES.each do |name|
      Logger.reset_state!
      with_native { Logger.init(level: name) }

      assert_equal name, Logger.logger_level
    end
  end

  def test_level_strings_case_insensitive
    %w[WARN Warn warn].each do |text|
      Logger.reset_state!
      @init_calls.clear
      with_native { Logger.init(level: text) }

      assert_equal [[Logger::LEVELS[:warn], nil]], @init_calls
    end
  end

  def test_level_unknown_name
    with_native do
      assert_raises(ArgumentError) { Logger.init(level: :verbose) }
      assert_raises(ArgumentError) { Logger.set_logger_config(level: "loud") }
    end

    assert_empty @init_calls
    refute_predicate Logger, :configured?
  end

  def test_level_invalid_types
    levels = [1, Object.new, [:warn]]
    with_native do
      assert_each_raises(ArgumentError, levels) { |level| Logger.init(level: level) }
      assert_each_raises(ArgumentError, levels) { |level| Logger.enabled?(level) }
      assert_raises(ArgumentError) { Logger.enabled?(nil) }
    end

    assert_empty @init_calls
  end

  def test_file_name_empty_becomes_null
    with_native { Logger.init(file_name: "") }

    assert_equal [[nil, nil]], @init_calls
  end

  def test_file_name_non_string
    file_names = [:name, 1, Object.new]
    with_native do
      assert_each_raises(ArgumentError, file_names) { |file_name| Logger.init(file_name: file_name) }
    end

    assert_empty @init_calls
  end

  # ---------------------------------------------------------------------------
  # enabled?
  # ---------------------------------------------------------------------------

  def test_enabled
    with_native { Logger.init(level: :info) }

    assert Logger.enabled?(:warn)
    assert Logger.enabled?(:info)
    refute Logger.enabled?(:debug)
  end

  def test_enabled_before_init_uses_default_level
    assert Logger.enabled?(:error)
    assert Logger.enabled?(:warn)
    refute Logger.enabled?(:info)
    assert_equal :warn, Logger.logger_level
    refute_predicate Logger, :configured?
  end

  def test_enabled_thresholds_at_every_level
    LEVEL_NAMES.each do |configured|
      Logger.reset_state!
      with_native { Logger.set_logger_config(level: configured) }

      LEVEL_NAMES.each do |requested|
        expected = requested != :off && configured != :off && Logger::LEVELS[requested] <= Logger::LEVELS[configured]

        assert_equal expected, Logger.enabled?(requested), "configured=#{configured} requested=#{requested}"
      end
    end
  end

  def test_enabled_accepts_strings
    assert Logger.enabled?("ERROR")
  end

  # ---------------------------------------------------------------------------
  # log
  # ---------------------------------------------------------------------------

  def test_log
    with_native do
      Logger.init(level: :info)

      assert_nil Logger.log(:info, LOG_IDENTIFIER, LOG_MESSAGE)
    end

    assert_equal [[:info, LOG_IDENTIFIER, LOG_MESSAGE]], @log_calls
    assert_all_returned_freed_once
  end

  def test_log_at_every_enabled_level
    with_native do
      Logger.init(level: :trace)
      %i[error warn info debug trace].each { |level| Logger.log(level, LOG_IDENTIFIER, LOG_MESSAGE) }
    end

    assert_equal %i[error warn info debug trace], @log_calls.map(&:first)
    assert_all_returned_freed_once
  end

  def test_log_accepts_string_level
    with_native do
      Logger.init(level: :info)
      Logger.log("INFO", LOG_IDENTIFIER, LOG_MESSAGE)
    end

    assert_equal [:info], @log_calls.map(&:first)
  end

  def test_log_filters_below_threshold
    with_native do
      Logger.init(level: :warn)
      Logger.log(:info, LOG_IDENTIFIER, LOG_MESSAGE)
      Logger.log(:trace, LOG_IDENTIFIER, LOG_MESSAGE)
    end

    assert_empty @log_calls
  end

  def test_log_never_emits_when_configured_off
    with_native do
      Logger.init(level: :off)
      LEVEL_NAMES.each { |level| Logger.log(level, LOG_IDENTIFIER, LOG_MESSAGE) }
    end

    assert_empty @log_calls
  end

  def test_log_off_level_never_reaches_native
    with_native do
      Logger.init(level: :trace)

      assert_nil Logger.log(:off, LOG_IDENTIFIER, LOG_MESSAGE)
    end

    assert_empty @log_calls
  end

  def test_log_invalid_level_does_not_initialize
    with_native do
      assert_raises(ArgumentError) { Logger.log(nil, LOG_IDENTIFIER, LOG_MESSAGE) }
    end

    assert_empty @init_calls
    assert_empty @log_calls
    refute_predicate Logger, :configured?
  end

  def test_log_first_use_initializes_default
    with_native { Logger.log(:error, LOG_IDENTIFIER, LOG_MESSAGE) }

    assert_equal [[nil, nil]], @init_calls
    assert_predicate Logger, :configured?
    assert_equal 1, @log_calls.size
  end

  def test_log_first_use_initializes_once
    with_native do
      Logger.log(:error, LOG_IDENTIFIER, LOG_MESSAGE)
      Logger.log(:error, LOG_IDENTIFIER, LOG_MESSAGE)
    end

    assert_equal 1, @init_calls.size
  end

  def test_log_first_use_filters_with_default_level
    with_native { Logger.log(:info, LOG_IDENTIFIER, LOG_MESSAGE) }

    assert_equal 1, @init_calls.size
    assert_empty @log_calls
  end

  def test_log_first_use_init_failure_raises
    with_native(init: ->(*) { native_result(error: NATIVE_ERROR) }) do
      error = assert_raises(Valkey::LoggerError) { Logger.log(:error, LOG_IDENTIFIER, LOG_MESSAGE) }

      assert_equal "Logger initialization failed: #{NATIVE_ERROR}", error.message
    end

    assert_empty @log_calls
  end

  def test_log_does_not_deadlock_on_first_use
    with_native do
      thread = Thread.new { Logger.log(:error, LOG_IDENTIFIER, LOG_MESSAGE) }

      assert thread.join(TIMEOUT), "log deadlocked on first use"
    end
  end

  def test_log_converts_non_strings
    log_at_info(:symbol_id, 42)

    assert_equal [[:info, "symbol_id", "42"]], @log_calls
  end

  def test_log_utf8_text
    log_at_info("id", "café ✓")

    assert_equal "café ✓".b, @log_calls.first.last.b
  end

  def test_log_non_utf8_encoding
    latin1_text = ACCENTED_TEXT.encode(Encoding::ISO_8859_1)
    log_at_info(latin1_text, latin1_text)

    assert_equal [ACCENTED_TEXT.b, ACCENTED_TEXT.b], @log_calls.first.drop(1)
  end

  def test_log_preserves_utf8_in_binary_strings
    with_native { Logger.log(:warn, ACCENTED_TEXT.b, "José".b) }

    assert_equal [[:warn, ACCENTED_TEXT.b, "José".b]], @log_calls
  end

  def test_log_invalid_utf8_is_replaced
    invalid = "ok\xFF".dup.force_encoding(Encoding::UTF_8)
    log_at_info("id", invalid)

    assert_equal "ok�".b, @log_calls.first.last.b
  end

  def test_log_binary_string_with_high_bytes
    identifier = "id\xFF".b
    message = ACCENTED_TEXT.b + "\xFF\xFE".b
    with_native { Logger.log(:warn, identifier, message) }

    assert_equal [[:warn, "id�".b, "#{ACCENTED_TEXT}��".b]], @log_calls
  end

  def test_log_preserves_embedded_nul_in_ffi_buffers
    identifier = "id\0tail"
    message = "head\0suffix"
    log = lambda do |_level, identifier_pointer, message_pointer|
      assert_equal "#{identifier}\0".b, identifier_pointer.read_bytes(identifier_pointer.size)
      assert_equal "#{message}\0".b, message_pointer.read_bytes(message_pointer.size)

      default_log
    end
    with_native(log: log) { assert_nil Logger.log(:warn, identifier, message) }

    assert_all_returned_freed_once
  end

  # ---------------------------------------------------------------------------
  # Attached error
  # ---------------------------------------------------------------------------

  def test_log_with_error
    error = ArgumentError.new("bad input")
    error.set_backtrace(UTF8_BACKTRACE_FRAMES)
    full_message = error.method(:full_message)
    format = lambda do |**options|
      assert_equal({ highlight: false, order: :top }, options)
      full_message.call(**options)
    end

    error.stub(:full_message, format) do
      expected = "#{LOG_MESSAGE}: #{UTF8_BACKTRACE_FRAMES.first}: bad input (ArgumentError)\n" \
                 "\tfrom #{UTF8_BACKTRACE_FRAMES.last}\n"
      assert_equal expected, assert_logs_with_error(LOG_MESSAGE, error)
    end
  end

  def test_log_with_error_without_backtrace
    error = RuntimeError.new("never raised")

    assert_equal "#{LOG_MESSAGE}: never raised (RuntimeError)", assert_logs_with_error(LOG_MESSAGE, error)
  end

  def test_log_with_error_with_empty_backtrace
    error = RuntimeError.new("no frames")
    error.set_backtrace([])

    assert_equal "#{LOG_MESSAGE}: no frames (RuntimeError)", assert_logs_with_error(LOG_MESSAGE, error)
  end

  def test_log_with_error_nil
    log_at_info(error: nil)

    assert_equal LOG_MESSAGE, @log_calls.first.last
  end

  def test_log_with_error_non_utf8_message
    text = assert_logs_with_error(LOG_MESSAGE, RuntimeError.new(ACCENTED_TEXT.encode(Encoding::ISO_8859_1)))

    assert_predicate text, :valid_encoding?
    assert_includes text, ACCENTED_TEXT
  end

  def test_log_with_error_binary_message_with_high_bytes
    text = assert_logs_with_error(LOG_MESSAGE, RuntimeError.new(BINARY_HIGH_BYTES))

    assert_predicate text, :valid_encoding?
    assert_includes text, "ok#{REPLACEMENT_CHARACTER}"
  end

  def test_log_with_error_mixed_encodings
    text = assert_logs_with_error(ACCENTED_TEXT.encode(Encoding::ISO_8859_1), raised_error("jos\u00E9 failed"))

    assert_predicate text, :valid_encoding?
    assert_includes text, ACCENTED_TEXT
    assert_includes text, "jos\u00E9 failed"
  end

  def test_log_with_error_mixed_encodings_binary_error_message
    text = assert_logs_with_error(ACCENTED_TEXT, raised_error(BINARY_ACCENTED_BYTES))

    assert_predicate text, :valid_encoding?
    assert_includes text, ACCENTED_TEXT
    assert_includes text, "bad é"
  end

  def test_log_with_error_incompatible_backtrace
    error = RuntimeError.new(BINARY_ACCENTED_BYTES)
    error.set_backtrace(UTF8_BACKTRACE_FRAMES)
    text = assert_logs_with_error(LOG_MESSAGE, error)

    assert_predicate text, :valid_encoding?
    assert_includes text, "RuntimeError"
    assert_includes text, "bad é"
    UTF8_BACKTRACE_FRAMES.each { |frame| assert_includes text, frame }
  end

  def test_log_with_error_incompatible_backtrace_layout
    error = RuntimeError.new(BINARY_ACCENTED_BYTES)
    error.set_backtrace(UTF8_BACKTRACE_FRAMES)
    text = assert_logs_with_error(LOG_MESSAGE, error)

    expected_suffix = "#{UTF8_BACKTRACE_FRAMES.first}: bad é (RuntimeError)\n\tfrom #{UTF8_BACKTRACE_FRAMES.last}"

    assert_equal "#{LOG_MESSAGE}: #{expected_suffix}", text
  end

  def test_log_with_error_incompatible_backtrace_frame
    error = raised_error("jos\u00E9 failed")
    error.set_backtrace([BINARY_BACKTRACE_FRAME, ASCII_BACKTRACE_FRAME])
    text = assert_logs_with_error(LOG_MESSAGE, error)

    assert_predicate text, :valid_encoding?
    assert_includes text, "jos\u00E9 failed"
    assert_includes text, "/tmp/caf#{REPLACEMENT_CHARACTER}/a.rb:1:in 'first'"
    assert_includes text, ASCII_BACKTRACE_FRAME
  end

  def test_log_with_error_non_utf8_class_name
    error = LATIN1_ERROR_CLASS.new(UTF8_ERROR_MESSAGE)
    error.set_backtrace([ASCII_BACKTRACE_FRAME])
    text = assert_logs_with_error(LOG_MESSAGE, error)

    assert_predicate text, :valid_encoding?
    assert_includes text, "CaféError"
    assert_includes text, UTF8_ERROR_MESSAGE
    assert_includes text, ASCII_BACKTRACE_FRAME
  end

  def test_log_with_error_non_utf8_class_name_without_backtrace
    error = LATIN1_ERROR_CLASS.new(UTF8_ERROR_MESSAGE)
    text = assert_logs_with_error(LOG_MESSAGE, error)

    assert_equal "#{LOG_MESSAGE}: #{UTF8_ERROR_MESSAGE} (TestLogger::CaféError)", text
  end

  # ---------------------------------------------------------------------------
  # Emission failures
  # ---------------------------------------------------------------------------

  def test_log_native_error_warns_and_frees
    failing = ->(*) { native_result(error: NATIVE_ERROR) }
    _, stderr = capture_io { assert_nil log_at_info(log: failing) }

    assert_includes stderr, "Valkey::Logger: failed to log message: #{NATIVE_ERROR}"
    assert_all_returned_freed_once
  end

  def test_log_null_result_warns_without_freeing
    _, stderr = capture_io { assert_nil log_at_info(log: ->(*) { FFI::Pointer::NULL }) }

    assert_includes stderr, "Valkey::Logger: failed to log message"
    assert_all_returned_freed_once
  end

  def test_log_native_exception_is_contained
    _, stderr = capture_io { assert_nil log_at_info(log: ->(*) { raise IOError, "disk gone" }) }

    assert_includes stderr, "disk gone"
  end

  def test_log_frees_result_when_reading_fails
    result = native_result
    with_native { Logger.init(level: :info) }
    _, stderr = capture_io do
      with_unreadable_results(log: ->(*) { result }) { Logger.log(:info, LOG_IDENTIFIER, LOG_MESSAGE) }
    end

    assert_includes stderr, UNREADABLE_RESULT
    assert_all_returned_freed_once
  end

  def test_log_contains_error_formatting_failure
    broken = RuntimeError.new("broken")
    broken.set_backtrace([ASCII_BACKTRACE_FRAME])
    broken.define_singleton_method(:full_message) { |**| raise TypeError, "cannot format" }
    _, stderr = capture_io { assert_nil log_at_info(error: broken) }

    assert_includes stderr, "cannot format"
    assert_empty @log_calls
  end

  # ---------------------------------------------------------------------------
  # reset_state!
  # ---------------------------------------------------------------------------

  def test_reset_state
    with_native { Logger.init(level: :trace) }
    Logger.reset_state!

    refute_predicate Logger, :configured?
    assert_equal Logger::DEFAULT_LEVEL, Logger.logger_level
  end

  # ---------------------------------------------------------------------------
  # Concurrency
  # ---------------------------------------------------------------------------

  def test_set_logger_config_serializes_concurrent_reconfiguration
    first = -> { Logger.set_logger_config(level: :info) }
    second = -> { Logger.set_logger_config(level: :debug) }

    assert_threads_finish_after_held_init(first, second) { assert_equal 1, @init_calls.size }

    assert_equal [Logger::LEVELS[:info], Logger::LEVELS[:debug]], @init_calls.map(&:first)
    assert_equal :debug, Logger.logger_level
  end

  def test_init_is_serialized_with_reconfiguration
    first = -> { Logger.init(level: :info) }
    second_init = -> { Logger.init(level: :debug) }
    reconfigure = -> { Logger.set_logger_config(level: :error) }

    assert_threads_finish_after_held_init(first, second_init, reconfigure) { assert_equal 1, @init_calls.size }

    assert_equal [Logger::LEVELS[:info], Logger::LEVELS[:error]], @init_calls.map(&:first)
    assert_equal :error, Logger.logger_level
  end

  def test_log_first_use_is_serialized_with_reconfiguration
    first_use = -> { Logger.log(:error, LOG_IDENTIFIER, LOG_MESSAGE) }
    reconfigure = -> { Logger.set_logger_config(level: :debug) }

    assert_threads_finish_after_held_init(first_use, reconfigure) { assert_equal [[nil, nil]], @init_calls }

    assert_equal [[nil, nil], [Logger::LEVELS[:debug], nil]], @init_calls
    assert_equal :debug, Logger.logger_level
  end

  # ---------------------------------------------------------------------------
  # Native smoke test
  # ---------------------------------------------------------------------------

  def test_log_native_smoke
    Dir.mktmpdir("valkey-logger-smoke") do |directory|
      arguments = ENV["TEST_INSTALLED_GEM"] ? [] : ["-I#{LIB_DIR}"]
      _, stderr, status = Open3.capture3(
        { "GLIDE_LOG_DIR" => File.join(directory, "logs") },
        RbConfig.ruby, *arguments, "-e", SMOKE_SCRIPT,
        chdir: directory
      )

      assert_predicate status, :success?, "#{SMOKE_TIMEOUT_MESSAGE}: #{stderr}"
    end
  end
end
