# frozen_string_literal: true

$LOAD_PATH.unshift File.expand_path("../../lib", __dir__)

require "minitest/autorun"
require_relative "../support/helper/version"
require_relative "../support/helper/search_capability"

class SearchCapabilityTest < Minitest::Test
  def module_list(packed_version)
    [{ "name" => "json", "ver" => 10_100 }, { "name" => "search", "ver" => packed_version }]
  end

  def test_decodes_packed_module_version
    assert_equal "1.3.0", Helper::SearchCapability.decode_module_version(66_304)
    assert_equal "1.2.1", Helper::SearchCapability.decode_module_version(66_049)
  end

  def test_search_module_version_is_nil_when_not_loaded
    assert_nil Helper::SearchCapability.search_module_version([{ "name" => "json", "ver" => 10_100 }])
  end

  def test_nothing_unmet_for_search_one_three
    unmet = Helper::SearchCapability.unmet_requirements(module_list(66_304), { "search.emulate-release" => "1.3.0" })

    assert_empty unmet
  end

  def test_old_module_version_is_unmet
    unmet = Helper::SearchCapability.unmet_requirements(module_list(66_049), { "search.emulate-release" => "1.3.0" })

    assert_equal({ "search module version" => "1.2.1" }, unmet)
  end

  def test_old_emulate_release_is_unmet
    unmet = Helper::SearchCapability.unmet_requirements(module_list(66_304), { "search.emulate-release" => "1.2.0" })

    assert_equal({ "search.emulate-release" => "1.2.0" }, unmet)
  end

  def test_missing_module_and_config_are_unmet
    unmet = Helper::SearchCapability.unmet_requirements([], {})

    assert_equal ["search module version", "search.emulate-release"], unmet.keys
  end
end
