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

  namespace :homepage do
    desc "Put the home page blocks in the order of design doc-jw4; safe to run again (plan doc-9ma task 3)"
    task arrange: :environment do
      result = Harmony::HomepageLayout.new(organization: Decidim::Organization.sole).call
      puts "published: #{result[:published].join(", ")}"
      puts "removed: #{result[:removed].join(", ")}"
    end
  end

  namespace :spaces do
    desc "Create the refounding process, the volunteer group, and the general forum, unpublished (doc-njn task 10)"
    task create: :environment do
      result = Harmony::NewSpaces.new(organization: Decidim::Organization.sole).call
      puts "created #{result[:created]}"
    end
  end

  namespace :mail do
    desc "Queue a plain test email to the address, through Sidekiq and the organisation's SMTP settings: harmony:mail:check[address]"
    task :check, [:to] => :environment do |_task, args|
      Harmony::MailCheckMailer.check(organization: Decidim::Organization.sole, to: args.fetch(:to)).deliver_later
      puts "queued a test email to #{args.fetch(:to)}"
    end
  end
end
