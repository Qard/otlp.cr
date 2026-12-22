require "json"
require "base64"
require "protobuf"

require "./otlp/errors"
require "./otlp/common"
require "./otlp/traces"
require "./otlp/metrics"
require "./otlp/logs"
require "./otlp/profiles"
require "./otlp/proto_codec"
require "./otlp/json_codec"

module OTLP
  VERSION = "0.1.0"
end
