# page/per_page pagination with a `meta` block, shared by article lists.
module Paginatable
  extend ActiveSupport::Concern

  DEFAULT_PER_PAGE = 10
  MAX_PER_PAGE = 100
  # Keeps OFFSET within PostgreSQL's bigint range; a larger offset raises
  # PG::NumericValueOutOfRange (a 500) instead of returning an empty page.
  MAX_PAGE = 1_000_000

  private
    # Returns [ records on the requested page, meta hash ]. +scope+ must be ordered.
    def paginate(scope)
      total_count = scope.count
      page, per_page = pagination_params
      records = scope.offset((page - 1) * per_page).limit(per_page)

      meta = { page: page, per_page: per_page, total_count: total_count, total_pages: (total_count.to_f / per_page).ceil }
      [ records, meta ]
    end

    def pagination_params
      page = params[:page].to_i.clamp(1, MAX_PAGE)
      per_page = params[:per_page].to_i
      per_page = DEFAULT_PER_PAGE if per_page < 1
      [ page, [ per_page, MAX_PER_PAGE ].min ]
    end
end
