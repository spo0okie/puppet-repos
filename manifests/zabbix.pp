# Настраивает репозиторий Zabbix для текущего выпуска ОС.
class repos::zabbix {
  $matrix = {
    'Debian' => { '13' => '7.4', '12' => '7.2', '11' => '7.2', '10' => '7.0', '9'  => '6.0', },
    'Ubuntu' => { '24.04' => '7.2', '22.04' => '7.2', '20.04' => '7.2', '18.04' => '7.0', '16.04' => '7.0', },
    'RedHat' => { '8' => '7.2', '7' => 'local', '6' => 'local', '5' => 'local', },
    'CentOS' => { '8' => '7.2', '7' => 'local', '6' => 'local', '5' => 'local', },
    'SLES'   => { '15' => '7.2', },
  }

  $os        = $facts['os']['name']
  $release   = $facts['os']['release']['major']
  $ver = $matrix[$os][$release]
  $os_lc = downcase($os)

  if $ver == undef {
    fail("Zabbix: OS ${os} ${release} is not supported")
  }

  case $os {
    'Debian','Ubuntu': {
      $pkg = "zabbix-release_latest_${ver}+${os_lc}${release}_all.deb"

      if versioncmp($ver, '7.0') >= 0 {
        # В пакетах Zabbix 7.x отдельный список репозитория плагинов больше не поставляется.
        file { '/etc/apt/sources.list.d/zabbix-agent2-plugins.list':
          ensure => absent,
          before => Exec['install_zabbix_repo'],
        }
      }

      $codename = $facts['os']['distro']['codename']
      # Берём адрес основного репозитория из поставляемого deb: на узле APT может читать .sources.
      $repo_uri = "dpkg-deb --fsys-tarfile /tmp/${pkg} | tar -xO ./etc/apt/sources.list.d/zabbix.list | awk '\$1 == \"deb\" { print \$2; exit }'"
      # Сверяем адрес и выпуск в общем списке индексов, исключая совпадения с базовым Debian.
      $index_check = "uri=\$(${repo_uri}) && test -n \"\$uri\" && LC_ALL=C apt-cache policy | grep -F \" \$uri ${codename}/main \" >/dev/null"

      file { "/tmp/${pkg}":
        source => "puppet:///modules/repos/zabbix/${pkg}",
      }
      -> exec { 'install_zabbix_repo':
        # При смене ОС принимаем конфигурацию репозитория из deb без вопросов dpkg.
        # Восстанавливаем также отсутствующие конфигурационные файлы этого пакета.
        # confask вместе с confnew заменяет изменённые конфиги и при той же версии deb.
        # После обновления APT проверяем, что индекс репозитория доступен.
        command  => "dpkg --force-confask --force-confnew --force-confmiss -i /tmp/${pkg} && apt-get -o APT::Update::Error-Mode=any update && ${index_check}",
        # После apt remove версия остаётся в dpkg; сверяем статус и версию с нужным deb.
        unless   => "test \"$(dpkg-query -W -f='\${Status} \${Version}' zabbix-release)\" = \"install ok installed $(dpkg-deb -f /tmp/${pkg} Version)\" && ${index_check}",
        # Команда и проверка используют возможности shell: && и подстановку команд.
        provider => shell,
        # Показываем предупреждения APT даже при нулевом коде завершения команды.
        logoutput => true,
        path     => ['/bin','/usr/bin','/sbin','/usr/sbin'],
      }
    }

    'RedHat','CentOS','SLES': {
      if $ver == 'local' {
        package { 'zabbix-release':
          ensure => absent,
        }

        file { "/etc/yum.repos.d/zabbix-centos${release}.repo":
          ensure => file,
          mode   => '0644',
          source => "puppet:///modules/repos/zabbix/centos${release}.repo",
        }
      } else {
        # В имени RPM для SUSE используется суффикс sles, для RedHat и CentOS — el.
        $rpm_dist = $os ? {
          'SLES'  => 'sles',
          default => 'el',
        }
        $pkg = "zabbix-release-latest-${ver}.${rpm_dist}${release}.noarch.rpm"

        file { '/etc/pki/rpm-gpg/RPM-GPG-KEY-ZABBIX-B5333005':
          ensure => file,
          mode   => '0644',
          source => 'puppet:///modules/repos/zabbix/RPM-GPG-KEY-ZABBIX-B5333005',
        }

        exec { 'import-zabbix-gpg-b5333005':
          command => '/bin/rpm --import /etc/pki/rpm-gpg/RPM-GPG-KEY-ZABBIX-B5333005',
          unless  => '/bin/rpm -q gpg-pubkey-b5333005',
          require => File['/etc/pki/rpm-gpg/RPM-GPG-KEY-ZABBIX-B5333005'],
        }

        file { "/tmp/${pkg}":
          source => "puppet:///modules/repos/zabbix/${pkg}",
        }

        ~> exec { 'install_zabbix_repo':
          command => "rpm -Uvh --nosignature /tmp/${pkg}",
          unless  => "rpm -q zabbix-release | grep ${ver}",
          path    => ['/bin','/usr/bin','/sbin','/usr/sbin'],
        }
      }
    }

    default: {
      raise('Unsupported OS')
    }
  }
}
