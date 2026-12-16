# frozen_string_literal: true

# Harmony's own tasks (plan doc-njn). The install has one organisation.
namespace :harmony do
  namespace :assemblies do
    desc "Create or update the assemblies from the old install's export: harmony:assemblies:import[json_path,images_dir]"
    task :import, [:json_path, :images_dir] => :environment do |_task, args|
      import = Harmony::AssemblyImport.new(organization: Decidim::Organization.sole,
                                           json_path: args.fetch(:json_path), images_dir: args.fetch(:images_dir))
      result = import.call
      puts "created #{result[:created]}, updated #{result[:updated]}"
    end

    desc "Compare the assemblies with the export; exits 1 on any difference: harmony:assemblies:verify[json_path,images_dir]"
    task :verify, [:json_path, :images_dir] => :environment do |_task, args|
      import = Harmony::AssemblyImport.new(organization: Decidim::Organization.sole,
                                           json_path: args.fetch(:json_path), images_dir: args.fetch(:images_dir))
      differences = import.verify
      if differences.empty?
        puts "assemblies match the export"
      else
        puts differences
        exit 1
      end
    end
  end

  namespace :spaces do
    desc "Create the refounding process, the volunteer group, and the general forum, unpublished (doc-njn task 10)"
    task create: :environment do
      result = Harmony::NewSpaces.new(organization: Decidim::Organization.sole).call
      puts "created #{result[:created]}"
    end
  end
end
