# frozen_string_literal: true

require "json"
require "yard"

YARD.parse("lib/**/*.rb")
docs = YARD::Registry.all(:method).filter_map do |method|
  next unless method.visibility == :public && !method.docstring.blank?
  next unless method.namespace.path.match?(/\AValkey(?:::Commands::\w+|::Pipeline|::PubSub::\w+)?\z/)

  tags = method.tags.filter_map do |tag|
    next unless %w[param option return raise].include?(tag.tag_name)

    [tag.tag_name, tag.name, Array(tag.types).join(", "), tag.text].compact.join(" ")
  end
  [method.path, ([method.docstring.to_s] + tags).join("\n")]
end.to_h
puts JSON.generate(docs)
