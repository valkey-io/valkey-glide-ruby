# frozen_string_literal: true

class Valkey
  # Process-wide logger shared with the native GLIDE core.
  #
  # Messages go to the console or to hourly rotated files written by the native logger. The configuration is
  # shared by every client in the process, and reconfiguring changes where future messages are written. The
  # `GLIDE_LOG_DIR` environment variable sets the directory for files (default `./glide-logs`).
  #
  # @example Log to the console at info level
  #   Valkey::Logger.init(level: :info)
  #   Valkey::Logger.log(:info, "my-app", "service started")
  #
  # @example Log to files and skip expensive messages
  #   Valkey::Logger.set_logger_config(level: :debug, file_name: "my-app")
  #   Valkey::Logger.log(:debug, "my-app", expensive_dump) if Valkey::Logger.enabled?(:debug)
  #
  # @example Attach an exception
  #   begin
  #     risky_call
  #   rescue StandardError => error
  #     Valkey::Logger.log(:error, "my-app", "risky call failed", error: error)
  #   end
  #
  # @example Disable logging
  #   Valkey::Logger.set_logger_config(level: :off)
  module Logger
    # Log levels mapped to their native values. A message is emitted when its value is less than or equal to the
    # configured level. `:off` is a configuration value only and is never emitted.
    LEVELS = {
      error: 0,
      warn: 1,
      info: 2,
      debug: 3,
      trace: 4,
      off: 5
    }.freeze

    # Level used when none is configured.
    DEFAULT_LEVEL = :warn

    @mutex = Mutex.new
    @configured = false
    @level = DEFAULT_LEVEL

    class << self
      # Configures the logger only if it has not been configured yet.
      #
      # Returns without validating the arguments when already configured. Use {set_logger_config} to replace an
      # existing configuration.
      #
      # @param [Symbol, String, nil] level - one of {LEVELS}; `nil` selects the native default (`:warn`)
      # @param [String, nil] file_name - log to files with this name instead of the console; `nil` or an empty
      #   string logs to the console
      #
      # @return [void]
      #
      # @raise [ArgumentError] if `:level` or `:file_name` is invalid
      # @raise [Valkey::LoggerError] if the file name cannot be converted to UTF-8 or native initialization fails
      def init(level: nil, file_name: nil)
        @mutex.synchronize do
          configure(level, file_name) unless @configured
        end
        nil
      end

      # Configures the logger, replacing any existing configuration.
      #
      # Messages logged before the call are not moved to the new destination.
      #
      # @param [Symbol, String, nil] level - one of {LEVELS}; `nil` selects the native default (`:warn`)
      # @param [String, nil] file_name - log to files with this name instead of the console; `nil` or an empty
      #   string logs to the console
      #
      # @return [void]
      #
      # @raise [ArgumentError] if `:level` or `:file_name` is invalid
      # @raise [Valkey::LoggerError] if the file name cannot be converted to UTF-8 or native configuration fails.
      #   The previous configuration stays in effect.
      def set_logger_config(level: nil, file_name: nil)
        @mutex.synchronize { configure(level, file_name) }
        nil
      end

      # Logs a message if `level` is enabled. Initializes the default logger on first use.
      #
      # Failures while emitting are reported to stderr and never raised.
      #
      # @param [Symbol, String] level - severity of the message, one of {LEVELS} except `:off`
      # @param [#to_s] identifier - context for the message
      # @param [#to_s] message - the message to log
      # @param [Exception, nil] error - exception whose class, message and backtrace are appended
      #
      # @return [void]
      #
      # @raise [ArgumentError] if `level` is invalid
      # @raise [Valkey::LoggerError] if first-use initialization fails
      def log(level, identifier, message, error: nil)
        level = normalize_level(level)
        init unless configured?
        return nil unless level_enabled?(level)

        emit(level, identifier, message, error)
        nil
      end

      # Tells whether a message at `level` would be emitted.
      #
      # Uses {DEFAULT_LEVEL} until the logger is configured. Always false for `:off`.
      #
      # @param [Symbol, String] level - one of {LEVELS}
      #
      # @return [Boolean]
      #
      # @raise [ArgumentError] if `level` is invalid
      def enabled?(level)
        level_enabled?(normalize_level(level))
      end

      # Returns the effective level reported by the native logger.
      #
      # @return [Symbol] the configured level, or {DEFAULT_LEVEL} before configuration
      def logger_level
        @level
      end

      # Tells whether the logger has been configured by this Ruby process.
      #
      # @return [Boolean]
      def configured?
        @configured
      end

      # Resets the Ruby-side state for isolated tests.
      #
      # Does not reset the process-wide native logger.
      #
      # @return [void]
      #
      # @api private
      def reset_state!
        @mutex.synchronize do
          @configured = false
          @level = DEFAULT_LEVEL
        end
      end

      private

      def configure(level, file_name)
        level = normalize_level(level) unless level.nil?
        file_name = normalize_file_name(file_name)
        @level = native_init(level, file_name)
        @configured = true
      end

      def normalize_level(level)
        name = level.downcase.to_sym if level.is_a?(String)
        name = level if level.is_a?(Symbol)
        return name if LEVELS.key?(name)

        raise ArgumentError, "unknown log level #{level.inspect}, expected one of #{LEVELS.keys.inspect}"
      end

      def normalize_file_name(file_name)
        return nil if file_name.nil?

        raise ArgumentError, "file_name must be a String or nil, got #{file_name.class}" unless file_name.is_a?(String)

        return nil if file_name.empty?
        return file_name if file_name.encoding == Encoding::BINARY

        file_name.encode(Encoding::UTF_8)
      rescue EncodingError => e
        raise LoggerError, "Logger initialization failed: File name cannot be converted to UTF-8: #{e.message}"
      end

      def level_enabled?(level)
        return false if level == :off || @level == :off

        LEVELS.fetch(level) <= LEVELS.fetch(@level)
      end

      def native_init(level, file_name)
        level_pointer = level && level_pointer_for(level)
        file_pointer = file_name && FFI::MemoryPointer.from_string(file_name)

        result_pointer = Bindings.logger_init(level_pointer, file_pointer)
        # Referencing the buffers here keeps them alive until the native call has returned.
        [level_pointer, file_pointer].compact.clear
        read_init_result(result_pointer)
      end

      def level_pointer_for(level)
        pointer = FFI::MemoryPointer.new(:int)
        pointer.write_int(Bindings::LogLevel[level])
        pointer
      end

      def read_init_result(result_pointer)
        raise LoggerError, "Logger init received a null pointer" if null_pointer?(result_pointer)

        begin
          result = Bindings::LogResult.new(result_pointer)
          error_message = read_native_error(result[:log_error])
          raise LoggerError, "Logger initialization failed: #{error_message}" if error_message

          level_name(result[:level])
        ensure
          Bindings.free_log_result(result_pointer)
        end
      end

      def level_name(native_level)
        native_level.is_a?(Symbol) ? native_level : LEVELS.key(native_level)
      end

      # Each part is converted to UTF-8 before joining: strings in incompatible encodings cannot be concatenated.
      def emit(level, identifier, message, attached_error)
        text = utf8_text(message)
        text = "#{text}: #{exception_text(attached_error)}" unless attached_error.nil?
        result_pointer = Bindings.glide_log(level, c_string(utf8_text(identifier)), c_string(text))
        failure = emission_failure(result_pointer)
        report_failure(failure) if failure
      rescue StandardError => e
        report_failure("#{e.class}: #{e.message}")
      end

      def utf8_text(value)
        text = value.to_s
        # FFI replies are tagged as binary even when they contain UTF-8.
        return text.dup.force_encoding(Encoding::UTF_8).scrub if text.encoding == Encoding::BINARY

        text.encode(Encoding::UTF_8, invalid: :replace, undef: :replace)
      end

      def exception_text(error)
        backtrace = error.backtrace
        return fallback_exception_text(error) if backtrace.nil? || backtrace.empty?

        utf8_text(error.full_message(highlight: false, order: :top))
      rescue EncodingError
        fallback_exception_text(error)
      end

      # Mirrors the top-order layout of Exception#full_message, built from separately converted parts.
      def fallback_exception_text(error)
        frames = (error.backtrace || []).map { |frame| utf8_text(frame) }
        summary = "#{utf8_text(error.message)} (#{utf8_text(error.class)})"
        return summary if frames.empty?

        first_frame, *remaining_frames = frames
        ["#{first_frame}: #{summary}", *remaining_frames.map { |frame| "\tfrom #{frame}" }].join("\n")
      end

      def emission_failure(result_pointer)
        return "log function returned a null pointer" if null_pointer?(result_pointer)

        begin
          read_native_error(Bindings::LogResult.new(result_pointer)[:log_error])
        ensure
          Bindings.free_log_result(result_pointer)
        end
      end

      def report_failure(detail)
        Kernel.warn("Valkey::Logger: failed to log message: #{detail}")
      end

      # Embedded NUL bytes are kept; the native side truncates at the first one.
      def c_string(text)
        FFI::MemoryPointer.from_string(text)
      end

      def null_pointer?(pointer)
        pointer.nil? || pointer.null?
      end

      def read_native_error(error_pointer)
        return nil if null_pointer?(error_pointer)

        error_pointer.read_string.force_encoding(Encoding::UTF_8).scrub
      end
    end
  end
end
