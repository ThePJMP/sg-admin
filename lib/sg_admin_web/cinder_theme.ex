defmodule SgAdminWeb.CinderTheme do
  @moduledoc """
  `daisy_ui` de Cinder con los textos secundarios en `/70`: las opacidades
  `/50` y `/60` del tema original no llegan a 4.5:1 sobre `base-100` (WCAG 1.4.3).
  Se activa con `config :cinder, default_theme: SgAdminWeb.CinderTheme`.
  """

  use Cinder.Theme
  extends :daisy_ui

  set :empty_class, "text-center py-8 text-base-content/70"
  set :filter_select_empty_class, "px-3 py-2 text-base-content/70 italic text-sm"
  set :filter_select_placeholder_class, "text-base-content/70"
  set :filter_multiselect_empty_class, "px-3 py-2 text-base-content/70 italic text-sm"

  set :filter_range_separator_class,
      "flex items-center px-1 text-sm font-medium text-base-content/70"

  set :pagination_count_class, "text-base-content/70 text-xs ml-2"
  set :sort_none_icon_class, "w-3 h-3 text-base-content/70"
end
