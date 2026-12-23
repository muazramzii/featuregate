class DocsController < WorkspaceController
  PAGES = { "quickstart" => "Quickstart", "api" => "Evaluation API", "sdks" => "SDKs", "concepts" => "How evaluation works", "troubleshooting" => "Troubleshooting" }.freeze

  def show
    authorize current_organization, :show?
    @page = PAGES.keys.find { |page| page == params[:page] } || raise(ActiveRecord::RecordNotFound)
  end
end
