# frozen_string_literal: true

class Valkey
  module RequestErrorType
    UNSPECIFIED = 0
    EXECABORT = 1
    TIMEOUT = 2
    DISCONNECT = 3
    CIRCUIT_BREAKER_OPEN = 4
  end
end
