module OTLP
  # Raised when encoding or decoding invalid, malformed, or unsupported OTLP
  # Protobuf or JSON payloads.
  class Error < Exception
  end
end
