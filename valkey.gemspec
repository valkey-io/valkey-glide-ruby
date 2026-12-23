# frozen_string_literal: true

require_relative "lib/valkey/version"

Gem::Specification.new do |spec|
  spec.name = "valkey-glide-rb"
  spec.version = Valkey::VERSION
  spec.authors = ["Valkey GLIDE Maintainers"]

  spec.summary = "A Ruby client library for Valkey"
  spec.description = "A Ruby client library for Valkey"
  spec.homepage = "https://github.com/valkey-io/valkey-glide-ruby"
  spec.license = "Apache-2.0"
  spec.required_ruby_version = ">= 3.0.0"

  spec.metadata["homepage_uri"] = spec.homepage
  spec.metadata["source_code_uri"] = spec.homepage
  spec.metadata["changelog_uri"] = "#{spec.homepage}/releases"
  spec.metadata["rubygems_mfa_required"] = "true"

  # Specify which files should be added to the gem when it is released.
  # The `git ls-files -z` loads the files in the RubyGem that have been added into git.
  # Native libraries (lib/valkey/native/**) are added separately since they're built during CD.
  gemspec = File.basename(__FILE__)
  spec.files = IO.popen(%w[git ls-files -z], chdir: __dir__, err: IO::NULL) do |ls|
    ls.readlines("\x0", chomp: true).reject do |file|
      (file == gemspec) ||
        file.start_with?(*%w[bin/ test/ spec/ features/ .git .github appveyor Gemfile valkey-glide/])
    end
  end + Dir.glob("lib/valkey/native/**/*").reject { |file| File.directory?(file) }
  spec.require_paths = ["lib"]

  spec.add_dependency "ffi", "~> 1.17.0"
end
